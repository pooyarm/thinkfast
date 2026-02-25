defmodule ThinkFast.LLM.Adapters.Anthropic do
  @moduledoc """
  Anthropic Messages API adapter.
  Supports Claude Sonnet and Haiku with automatic retry on transient failures.
  """

  @behaviour ThinkFast.LLM.Adapter

  require Logger

  @api_url "https://api.anthropic.com/v1/messages"
  @api_version "2023-06-01"
  @default_max_tokens 1024
  @request_timeout 60_000

  @models %{
    primary: "claude-sonnet-4-20250514",
    fast: "claude-haiku-4-5-20251001"
  }

  @impl true
  def chat(model, system_prompt, messages, opts \\ []) do
    model_string = Map.fetch!(@models, model)
    max_tokens = Keyword.get(opts, :max_tokens, @default_max_tokens)
    tools = Keyword.get(opts, :tools)

    body = %{
      model: model_string,
      max_tokens: max_tokens,
      system: system_prompt,
      messages: messages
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
    tool_result_blocks =
      Enum.map(tool_results, fn %{id: id, result: result} ->
        %{type: "tool_result", tool_use_id: id, content: result}
      end)

    [
      %{role: "assistant", content: raw_content},
      %{role: "user", content: tool_result_blocks}
    ]
  end

  @impl true
  def transform_tools(tools) do
    tools
  end

  @impl true
  def pricing do
    %{
      primary: %{input: 3.0 / 1_000_000, output: 15.0 / 1_000_000},
      fast: %{input: 0.25 / 1_000_000, output: 1.25 / 1_000_000}
    }
  end

  # --- Private ---

  defp do_request(body) do
    api_key = Application.get_env(:thinkfast, :anthropic_api_key)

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
          "Rate limited by Anthropic API, retrying in #{delay}ms (attempt #{attempts + 1}/#{max_retries})"
        )

        Process.sleep(delay)
        request_with_retry(api_key, body, attempts + 1, max_retries)

      {:ok, %{status: 429}} ->
        {:error, :rate_limited}

      {:ok, %{status: status}} when status >= 500 and attempts < 1 ->
        Logger.warning("Anthropic API server error (#{status}), retrying in 2s")
        Process.sleep(2_000)
        request_with_retry(api_key, body, attempts + 1, max_retries)

      {:ok, %{status: status, body: resp_body}} ->
        Logger.error("Anthropic API error: status=#{status} body=#{inspect(resp_body)}")
        {:error, {:api_error, status, resp_body}}

      {:error, %Req.TransportError{reason: :timeout}} ->
        {:error, :timeout}

      {:error, %Req.TransportError{reason: reason}} ->
        Logger.error("Network error calling Anthropic API: #{inspect(reason)}")
        {:error, :network_error}

      {:error, reason} ->
        Logger.error("Unexpected error calling Anthropic API: #{inspect(reason)}")
        {:error, {:unexpected, reason}}
    end
  end

  defp make_request(api_key, body) do
    Req.post(@api_url,
      body: body,
      headers: %{
        "x-api-key" => api_key,
        "anthropic-version" => @api_version,
        "content-type" => "application/json"
      },
      receive_timeout: @request_timeout,
      connect_options: [timeout: 10_000],
      retry: false
    )
  end

  defp parse_success(%{"stop_reason" => "tool_use", "content" => content, "usage" => usage}) do
    tool_blocks =
      Enum.filter(content, fn block -> block["type"] == "tool_use" end)
      |> Enum.map(fn block ->
        %{id: block["id"], name: block["name"], input: block["input"]}
      end)

    text =
      Enum.find_value(content, nil, fn
        %{"type" => "text", "text" => t} -> t
        _ -> nil
      end)

    {:ok,
     %{
       tool_use: tool_blocks,
       text: text,
       raw_content: content,
       usage: %{
         input_tokens: usage["input_tokens"],
         output_tokens: usage["output_tokens"]
       }
     }}
  end

  defp parse_success(%{"content" => content, "usage" => usage}) when is_list(content) do
    text =
      Enum.find_value(content, "", fn
        %{"type" => "text", "text" => t} -> t
        _ -> nil
      end) || ""

    {:ok,
     %{
       content: text,
       usage: %{
         input_tokens: usage["input_tokens"],
         output_tokens: usage["output_tokens"]
       }
     }}
  end

  defp parse_success(body) do
    Logger.error("Unexpected Anthropic API response format: #{inspect(body)}")
    {:error, {:unexpected_response, body}}
  end

  defp retry_delay(%{headers: headers}, attempt) do
    retry_after = get_header(headers, "retry-after")

    case retry_after do
      nil ->
        backoff(attempt)

      [value] ->
        case Integer.parse(value) do
          {seconds, _} -> seconds * 1_000
          :error -> backoff(attempt)
        end

      value ->
        case Integer.parse(value) do
          {seconds, _} -> seconds * 1_000
          :error -> backoff(attempt)
        end
    end
  end

  defp get_header(%{} = headers, key), do: Map.get(headers, key)

  defp backoff(attempt), do: :math.pow(2, attempt) |> round() |> Kernel.*(1_000)
end
