alias ThinkFast.Codebase.{Analyzer, FileTree, TechDetector}

repo_path = Path.expand(".", __DIR__ <> "/..")

IO.puts("=== ThinkFast Codebase Analyzer Validation ===")
IO.puts("Target repo: #{repo_path}\n")

# --- Test 1: File tree ---
IO.puts("--- Test 1: File tree walk ---")
files = FileTree.walk(repo_path)
IO.puts("  Files found: #{length(files)}")

excluded_dirs = files |> Enum.filter(fn f ->
  parts = Path.split(f.path)
  Enum.any?(parts, fn p -> p in ["_build", "deps", ".git", "node_modules"] end)
end)
if excluded_dirs == [] do
  IO.puts("  PASS: No _build, deps, or .git files included")
else
  IO.puts("  FAIL: Found excluded files: #{inspect(Enum.map(excluded_dirs, & &1.path))}")
end

sample_files = files |> Enum.take(5) |> Enum.map(& &1.path)
IO.puts("  Sample files: #{inspect(sample_files)}\n")

# --- Test 2: Formatted tree ---
IO.puts("--- Test 2: Formatted tree (first 20 lines) ---")
tree = FileTree.format_tree(files)
tree |> String.split("\n") |> Enum.take(20) |> Enum.each(&IO.puts("  #{&1}"))
IO.puts("  ...\n")

# --- Test 3: Tech detector ---
IO.puts("--- Test 3: Tech stack detection ---")
stack = TechDetector.detect(repo_path)
IO.puts("  Languages: #{inspect(stack.languages)}")
Enum.each(stack.manifests, fn m ->
  IO.puts("  #{m.file} (#{m.type}): #{Enum.join(m.deps, ", ")}")
end)

if Enum.any?(stack.manifests, fn m -> m.file == "mix.exs" end) do
  IO.puts("  PASS: mix.exs detected")
else
  IO.puts("  FAIL: mix.exs not detected")
end
IO.puts("")

# --- Test 4: Analyzer GenServer ---
IO.puts("--- Test 4: Analyzer GenServer ---")
{:ok, pid} = Analyzer.start_link(repo_path)

# Poll for overview (LLM call runs async in a Task)
IO.puts("  Waiting for LLM overview generation...")

overview_result =
  Enum.reduce_while(1..15, nil, fn attempt, _acc ->
    Process.sleep(2_000)
    case Analyzer.get_overview(pid) do
      {:ok, overview} ->
        {:halt, {:ok, overview}}
      {:loading, _partial} ->
        IO.puts("    ...still loading (attempt #{attempt}/15)")
        {:cont, nil}
    end
  end)

case overview_result do
  {:ok, overview} ->
    IO.puts("  PASS: Overview ready (#{String.length(overview)} chars)")
    IO.puts("  First 500 chars:")
    IO.puts("  #{String.slice(overview, 0, 500)}...")
  nil ->
    IO.puts("  WARN: Overview did not complete in 30s")
end
IO.puts("")

# --- Test 5: read_file ---
IO.puts("--- Test 5: read_file ---")
case Analyzer.read_file(pid, "mix.exs") do
  {:ok, contents} ->
    IO.puts("  PASS: mix.exs read (#{String.length(contents)} chars)")
  {:error, reason} ->
    IO.puts("  FAIL: #{inspect(reason)}")
end

case Analyzer.read_file(pid, "nonexistent_file.txt") do
  {:error, :not_found} ->
    IO.puts("  PASS: nonexistent file returns :not_found")
  other ->
    IO.puts("  FAIL: expected :not_found, got #{inspect(other)}")
end
IO.puts("")

# --- Test 6: search ---
IO.puts("--- Test 6: search ---")
results = Analyzer.search(pid, "persona")
IO.puts("  Search 'persona' found #{length(results)} files:")
Enum.each(results, fn r -> IO.puts("    #{r.path}") end)

if length(results) >= 3 do
  IO.puts("  PASS: Found persona files")
else
  IO.puts("  WARN: Expected at least 3 persona files")
end

GenServer.stop(pid)

IO.puts("\n=== Validation complete ===")
