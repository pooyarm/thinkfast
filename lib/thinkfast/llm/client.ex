defmodule ThinkFast.LLM.Client do
  @moduledoc """
  HTTP client for the Anthropic Messages API.
  Supports Claude Sonnet and Haiku with automatic retry on transient failures.
  """

  require Logger

  @api_url "https://api.anthropic.com/v1/messages"
  @api_version "2023-06-01"
  @default_max_tokens 1024
  @request_timeout 60_000

  @models %{
    claude_sonnet: "claude-sonnet-4-20250514",
    claude_haiku: "claude-haiku-4-5-20251001"
  }

  @type model :: :claude_sonnet | :claude_haiku
  @type message :: %{role: String.t(), content: String.t()}
  @type usage :: %{input_tokens: non_neg_integer(), output_tokens: non_neg_integer()}
  @type chat_result :: {:ok, %{content: String.t(), usage: usage()}} | {:error, term()}

  @doc """
  Send a chat request to the Anthropic Messages API.

  ## Parameters
    - `model` - `:claude_sonnet` or `:claude_haiku`
    - `system_prompt` - The system message defining agent behavior
    - `messages` - List of `%{role: "user" | "assistant", content: "..."}` maps
    - `opts` - Optional keyword list:
      - `:max_tokens` - Max tokens in response (default: #{@default_max_tokens})
      - `:tools` - List of tool definition maps for Anthropic tool use
  """
  @spec chat(model(), String.t(), [message()], keyword()) :: chat_result()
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

    body = if tools, do: Map.put(body, :tools, tools), else: body

    do_request(Jason.encode!(body))
  end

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

  defp get_header(headers, key) when is_list(headers) do
    case List.keyfind(headers, key, 0) do
      {_, value} -> value
      nil -> nil
    end
  end

  defp backoff(attempt), do: :math.pow(2, attempt) |> round() |> Kernel.*(1_000)
end
