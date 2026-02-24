IO.puts("=== ThinkFast LLM Client Validation ===\n")

# Test 1: Haiku
IO.puts("Test 1: Claude Haiku basic call...")

case ThinkFast.LLM.Client.chat(
       :claude_haiku,
       "You are a helpful assistant. Respond in exactly one sentence.",
       [%{role: "user", content: "Say hello and tell me what model you are."}]
     ) do
  {:ok, %{content: content, usage: usage}} ->
    IO.puts("  PASS")
    IO.puts("  Response: #{content}")
    IO.puts("  Tokens: #{usage.input_tokens} in / #{usage.output_tokens} out\n")

  {:error, :missing_api_key} ->
    IO.puts("  SKIP: ANTHROPIC_API_KEY not set")
    IO.puts("  Run with: ANTHROPIC_API_KEY=your-key mix run scripts/validate_llm.exs\n")
    System.halt(1)

  {:error, reason} ->
    IO.puts("  FAIL: #{inspect(reason)}\n")
    System.halt(1)
end

# Test 2: Sonnet
IO.puts("Test 2: Claude Sonnet basic call...")

case ThinkFast.LLM.Client.chat(
       :claude_sonnet,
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
