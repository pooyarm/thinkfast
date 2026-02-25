IO.puts("=== ThinkFast LLM Client Validation ===\n")
IO.puts("Adapter: #{inspect(ThinkFast.LLM.Client.adapter())}\n")

# Test 1: Fast model
IO.puts("Test 1: Fast model basic call...")

case ThinkFast.LLM.Client.chat(
       :fast,
       "You are a helpful assistant. Respond in exactly one sentence.",
       [%{role: "user", content: "Say hello and tell me what model you are."}]
     ) do
  {:ok, %{content: content, usage: usage}} ->
    IO.puts("  PASS")
    IO.puts("  Response: #{content}")
    IO.puts("  Tokens: #{usage.input_tokens} in / #{usage.output_tokens} out\n")

  {:error, :missing_api_key} ->
    IO.puts("  SKIP: API key not set for configured adapter")
    IO.puts("  Set the appropriate env var (ANTHROPIC_API_KEY or OPENAI_API_KEY)\n")
    System.halt(1)

  {:error, reason} ->
    IO.puts("  FAIL: #{inspect(reason)}\n")
    System.halt(1)
end

# Test 2: Primary model
IO.puts("Test 2: Primary model basic call...")

case ThinkFast.LLM.Client.chat(
       :primary,
       "You are a helpful assistant. Respond in exactly one sentence.",
       [%{role: "user", content: "Say hello and tell me what model you are."}]
     ) do
  {:ok, %{content: content, usage: usage}} ->
    IO.puts("  PASS")
    IO.puts("  Response: #{content}")
    IO.puts("  Tokens: #{usage.input_tokens} in / #{usage.output_tokens} out\n")

  {:error, reason} ->
    IO.puts("  FAIL: #{inspect(reason)}\n")
    System.halt(1)
end

IO.puts("=== All tests passed ===")
