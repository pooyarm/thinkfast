alias ThinkFast.Persona
alias ThinkFast.Persona.Attributes
alias ThinkFast.Codebase.Analyzer
alias ThinkFast.Cost.Tracker, as: CostTracker
alias ThinkFast.Discussion.Orchestrator

repo_path = Path.expand(".", __DIR__ <> "/..")

IO.puts("=== ThinkFast Orchestrator Validation ===")
IO.puts("Target repo: #{repo_path}\n")

# --- Start all processes ---
IO.puts("Starting processes...")

{:ok, analyzer_pid} = Analyzer.start_link(repo_path)
IO.puts("  Analyzer started")

# Wait for overview to generate
IO.puts("  Waiting for codebase overview...")
Enum.reduce_while(1..20, nil, fn _, _ ->
  Process.sleep(2_000)
  case Analyzer.get_overview(analyzer_pid) do
    {:ok, _} -> {:halt, :ready}
    {:loading, _} -> {:cont, nil}
  end
end)
IO.puts("  Codebase overview ready")

{:ok, cost_pid} = CostTracker.start_link()
IO.puts("  CostTracker started")

personas =
  Attributes.all()
  |> Enum.map(fn attrs ->
    {:ok, pid} = Persona.start_link(attrs)
    {attrs.name, pid}
  end)
  |> Map.new()

IO.puts("  #{map_size(personas)} personas started: #{personas |> Map.keys() |> Enum.join(", ")}")

{:ok, orch_pid} = Orchestrator.start_link(
  personas: personas,
  analyzer_pid: analyzer_pid,
  cost_tracker_pid: cost_pid
)
IO.puts("  Orchestrator started")

# Subscribe self as the "LiveView"
Orchestrator.subscribe(orch_pid, self())

IO.puts("\n--- Sending question to the team ---\n")

topic = "What are the main modules in this codebase and how do they fit together? What would you prioritize improving?"
Orchestrator.human_message(orch_pid, topic)

# Listen for notifications
IO.puts("Listening for discussion events...\n")

defmodule Listener do
  def listen(timeout_ms \\ 180_000) do
    deadline = System.monotonic_time(:millisecond) + timeout_ms
    do_listen(deadline)
  end

  defp do_listen(deadline) do
    remaining = deadline - System.monotonic_time(:millisecond)

    if remaining <= 0 do
      IO.puts("\n  [TIMEOUT] Discussion did not complete within time limit.")
      :timeout
    else
      receive do
        {:orchestrator, {:typing, name}} ->
          IO.puts("  #{name} is typing...")
          do_listen(deadline)

        {:orchestrator, {:new_message, msg}} ->
          prefix = case msg.type do
            :human -> "[Human]"
            :agent -> "[#{msg.sender}]"
            :system -> "[System]"
          end
          content_preview = msg.content |> String.slice(0, 200)
          IO.puts("\n#{prefix}:")
          IO.puts("  #{content_preview}#{if String.length(msg.content) > 200, do: "...", else: ""}\n")
          do_listen(deadline)

        {:orchestrator, {:round_complete, round}} ->
          IO.puts("  --- Round #{round} complete ---\n")
          do_listen(deadline)

        {:orchestrator, {:cost_updated, cost}} ->
          IO.puts("  [Cost: $#{Float.round(cost.total_cost, 4)} | #{cost.total_input_tokens} in / #{cost.total_output_tokens} out]")
          do_listen(deadline)

        {:orchestrator, {:discussion_complete, result}} ->
          IO.puts("\n=== Discussion complete ===")
          case result do
            {:converged, summary} -> IO.puts("Result: CONVERGED\n#{summary}")
            {:max_rounds, summary} -> IO.puts("Result: MAX ROUNDS\n#{summary}")
            {:error, reason} -> IO.puts("Result: ERROR\n#{inspect(reason)}")
          end
          :done

        other ->
          IO.puts("  [Unknown message: #{inspect(other)}]")
          do_listen(deadline)
      after
        trunc(max(remaining, 0)) ->
          IO.puts("\n  [TIMEOUT] No more events.")
          :timeout
      end
    end
  end
end

result = Listener.listen()

# Print final cost
cost = CostTracker.get_cost(cost_pid)
IO.puts("\n--- Final Session Cost ---")
IO.puts("  Total: $#{Float.round(cost.total_cost, 4)}")
IO.puts("  Input tokens: #{cost.total_input_tokens}")
IO.puts("  Output tokens: #{cost.total_output_tokens}")

IO.puts("\n=== Validation #{if result == :done, do: "complete", else: "timed out"} ===")
