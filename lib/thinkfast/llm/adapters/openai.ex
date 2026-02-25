defmodule ThinkFast.LLM.Adapters.OpenAI do
  @moduledoc """
  OpenAI Chat Completions API adapter.
  Supports GPT-4o and GPT-4o-mini with automatic retry on transient failures.
  """

  @behaviour ThinkFast.LLM.Adapter

  require Logger

  @api_url "https://api.openai.com/v1/chat/completions"
  @default_max_tokens 1024
  @request_timeout 60_000

  @models %{
    primary: "gpt-4o",
    fast: "gpt-4o-mini"
  }

  @impl true
  def chat(model, system_prompt, messages, opts \\ []) do
    model_string = Map.fetch!(@models, model)
    max_tokens = Keyword.get(opts, :max_tokens, @default_max_tokens)
    tools = Keyword.get(opts, :tools)

    api_messages = [%{role: "system", content: system_prompt} | normalize_messages(messages)]

    body = %{
      model: model_string,
      max_tokens: max_tokens,
      messages: api_messages
    }

    body =
      if tools do
        Map.put(body, :tools, transform_tools(tools))
      else
        body
      end

    do_request(Jason.encode!(body))
  end

  @impl true
  def format_tool_round_messages(raw_content, tool_results) do
    text =
      Enum.find_value(List.wrap(raw_content), nil, fn
        %{"type" => "text", "text" => t} -> t
        _ -> nil
      end)

    tool_calls =
      List.wrap(raw_content)
      |> Enum.filter(fn block -> block["type"] == "tool_use" end)
      |> Enum.map(fn block ->
        %{
          id: block["id"],
          type: "function",
          function: %{
            name: block["name"],
            arguments: Jason.encode!(block["input"])
          }
        }
      end)

    assistant_msg = %{role: "assistant", content: text, tool_calls: tool_calls}

    tool_msgs =
      Enum.map(tool_results, fn %{id: id, result: result} ->
        %{role: "tool", tool_call_id: id, content: result}
      end)

    [assistant_msg | tool_msgs]
  end

  @impl true
  def transform_tools(tools) do
    Enum.map(tools, fn tool ->
      %{
        type: "function",
        function: %{
          name: tool.name || tool[:name],
          description: tool.description || tool[:description],
          parameters: tool.input_schema || tool[:input_schema]
        }
      }
    end)
  end

  @impl true
  def pricing do
    %{
      primary: %{input: 2.50 / 1_000_000, output: 10.0 / 1_000_000},
      fast: %{input: 0.15 / 1_000_000, output: 0.60 / 1_000_000}
    }
  end

  # --- Private ---

  defp normalize_messages(messages) do
    Enum.flat_map(messages, fn msg ->
      role = access_field(msg, :role)
      content = access_field(msg, :content)

      cond do
        role == "tool" ->
          [%{role: "tool", tool_call_id: access_field(msg, :tool_call_id), content: content}]

        Map.has_key?(msg, :tool_calls) || Map.has_key?(msg, "tool_calls") ->
          [msg]

        true ->
          [%{role: role, content: content}]
      end
    end)
  end

  defp access_field(map, key) when is_atom(key) do
    Map.get(map, key) || Map.get(map, Atom.to_string(key))
  end

  defp do_request(body) do
    api_key = Application.get_env(:thinkfast, :openai_api_key)

    if is_nil(api_key) or api_key == "" do
      {:error, :missing_api_key}
    else
      request_with_retry(api_key, body, _attempts = 0, _max_retries = 3)
    end
  end

  defp request_with_retry(api_key, body, attempts, max_retries) do
    case make_request(api_key, body) do
      {:ok, %{status: 200, body: resp_body}} ->
        parse_success(resp_body)

      {:ok, %{status: 401}} ->
        {:error, :unauthorized}

      {:ok, %{status: 403}} ->
        {:error, :forbidden}

      {:ok, %{status: 429} = resp} when attempts < max_retries ->
        delay = retry_delay(resp, attempts)

        Logger.warning(
          "Rate limited by OpenAI API, retrying in #{delay}ms (attempt #{attempts + 1}/#{max_retries})"
        )

        Process.sleep(delay)
        request_with_retry(api_key, body, attempts + 1, max_retries)

      {:ok, %{status: 429}} ->
        {:error, :rate_limited}

      {:ok, %{status: status}} when status >= 500 and attempts < 1 ->
        Logger.warning("OpenAI API server error (#{status}), retrying in 2s")
        Process.sleep(2_000)
        request_with_retry(api_key, body, attempts + 1, max_retries)

      {:ok, %{status: status, body: resp_body}} ->
        Logger.error("OpenAI API error: status=#{status} body=#{inspect(resp_body)}")
        {:error, {:api_error, status, resp_body}}

      {:error, %Req.TransportError{reason: :timeout}} ->
        {:error, :timeout}

      {:error, %Req.TransportError{reason: reason}} ->
        Logger.error("Network error calling OpenAI API: #{inspect(reason)}")
        {:error, :network_error}

      {:error, reason} ->
        Logger.error("Unexpected error calling OpenAI API: #{inspect(reason)}")
        {:error, {:unexpected, reason}}
    end
  end

  defp make_request(api_key, body) do
    Req.post(@api_url,
      body: body,
      headers: %{
        "authorization" => "Bearer #{api_key}",
        "content-type" => "application/json"
      },
      receive_timeout: @request_timeout,
      connect_options: [timeout: 10_000],
      retry: false
    )
  end

  defp parse_success(%{"choices" => [%{"message" => message} | _], "usage" => usage}) do
    tool_calls = message["tool_calls"]

    usage_map = %{
      input_tokens: usage["prompt_tokens"],
      output_tokens: usage["completion_tokens"]
    }

    if tool_calls && tool_calls != [] do
      tool_blocks =
        Enum.map(tool_calls, fn tc ->
          %{
            id: tc["id"],
            name: tc["function"]["name"],
            input: Jason.decode!(tc["function"]["arguments"])
          }
        end)

      raw_content = build_raw_content(message["content"], tool_calls)

      {:ok,
       %{
         tool_use: tool_blocks,
         text: message["content"],
         raw_content: raw_content,
         usage: usage_map
       }}
    else
      {:ok, %{content: message["content"] || "", usage: usage_map}}
    end
  end

  defp parse_success(body) do
    Logger.error("Unexpected OpenAI API response format: #{inspect(body)}")
    {:error, {:unexpected_response, body}}
  end

  defp build_raw_content(text, tool_calls) do
    text_blocks =
      if text && text != "" do
        [%{"type" => "text", "text" => text}]
      else
        []
      end

    tool_blocks =
      Enum.map(tool_calls, fn tc ->
        %{
          "type" => "tool_use",
          "id" => tc["id"],
          "name" => tc["function"]["name"],
          "input" => Jason.decode!(tc["function"]["arguments"])
        }
      end)

    text_blocks ++ tool_blocks
  end

  defp retry_delay(%{headers: headers}, attempt) do
    retry_after = get_header(headers, "retry-after")

    case retry_after do
      nil -> backoff(attempt)
      value -> parse_retry_after(value, attempt)
    end
  end

  defp parse_retry_after(value, attempt) when is_list(value) do
    case List.first(value) do
      nil -> backoff(attempt)
      v -> parse_retry_seconds(v, attempt)
    end
  end

  defp parse_retry_after(value, attempt), do: parse_retry_seconds(value, attempt)

  defp parse_retry_seconds(value, attempt) do
    case Integer.parse(value) do
      {seconds, _} -> seconds * 1_000
      :error -> backoff(attempt)
    end
  end

  defp get_header(%{} = headers, key), do: Map.get(headers, key)

  defp backoff(attempt), do: :math.pow(2, attempt) |> round() |> Kernel.*(1_000)
end
