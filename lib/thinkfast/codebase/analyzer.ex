defmodule ThinkFast.Codebase.Analyzer do
  @moduledoc """
  GenServer that indexes a target repository and serves queries from personas.
  On init, walks the file tree and detects tech stack synchronously,
  then generates an LLM overview asynchronously via handle_continue.
  """

  use GenServer

  require Logger

  alias ThinkFast.Codebase.{FileTree, TechDetector}
  alias ThinkFast.Cost.Tracker, as: CostTracker
  alias ThinkFast.LLM.Client

  defstruct [
    :repo_path,
    :cost_tracker_pid,
    :files,
    :tech_stack,
    :tree_string,
    :stack_string,
    :overview,
    file_cache: %{},
    summary_cache: %{}
  ]

  # --- Public API ---

  def start_link({repo_path, cost_tracker_pid}, opts \\ []) do
    GenServer.start_link(__MODULE__, {repo_path, cost_tracker_pid}, opts)
  end

  @doc """
  Returns the cached overview string (tree + stack + LLM summary).
  If the LLM summary is still generating, returns `{:loading, partial}`
  with the tree + stack as partial context.
  """
  def get_overview(pid) do
    GenServer.call(pid, :get_overview)
  end

  @doc "Reads file contents relative to repo root. Caches on first access."
  def read_file(pid, relative_path) do
    GenServer.call(pid, {:read_file, relative_path})
  end

  @doc "Searches file paths by substring match."
  def search(pid, query) do
    GenServer.call(pid, {:search, query})
  end

  @doc "Searches file contents for a pattern. Returns matching files with context snippets."
  def grep(pid, pattern, opts \\ []) do
    GenServer.call(pid, {:grep, pattern, opts}, 30_000)
  end

  @doc """
  Returns an LLM-generated summary of a specific file (cached).
  Makes a Haiku call on first access.
  """
  def analyze(pid, relative_path) do
    GenServer.call(pid, {:analyze, relative_path}, 90_000)
  end

  # --- Callbacks ---

  @impl true
  def init({repo_path, cost_tracker_pid}) do
    Logger.info("Analyzing repository at #{repo_path}...")

    files = FileTree.walk(repo_path)
    tech_stack = TechDetector.detect(repo_path)
    tree_string = FileTree.format_tree(files)
    stack_string = TechDetector.format_stack(tech_stack)

    state = %__MODULE__{
      repo_path: repo_path,
      cost_tracker_pid: cost_tracker_pid,
      files: files,
      tech_stack: tech_stack,
      tree_string: tree_string,
      stack_string: stack_string,
      overview: nil
    }

    {:ok, state, {:continue, :generate_overview}}
  end

  @impl true
  def handle_continue(:generate_overview, state) do
    parent = self()
    cost_tracker_pid = state.cost_tracker_pid

    Task.start(fn ->
      overview = generate_overview(state.tree_string, state.stack_string, cost_tracker_pid)
      send(parent, {:overview_ready, overview})
    end)

    {:noreply, state}
  end

  @impl true
  def handle_info({:overview_ready, overview}, state) do
    {:noreply, %{state | overview: overview}}
  end

  @impl true
  def handle_info(_msg, state), do: {:noreply, state}

  @impl true
  def handle_call(:get_overview, _from, state) do
    partial = "## File tree\n#{state.tree_string}\n\n## #{state.stack_string}"

    result =
      if state.overview do
        {:ok, "#{partial}\n\n## Architecture overview\n#{state.overview}"}
      else
        {:loading, partial}
      end

    {:reply, result, state}
  end

  @impl true
  def handle_call({:read_file, relative_path}, _from, state) do
    case Map.get(state.file_cache, relative_path) do
      nil ->
        full_path = Path.join(state.repo_path, relative_path)

        case File.read(full_path) do
          {:ok, contents} ->
            new_cache = Map.put(state.file_cache, relative_path, contents)
            {:reply, {:ok, contents}, %{state | file_cache: new_cache}}

          {:error, _} ->
            {:reply, {:error, :not_found}, state}
        end

      cached ->
        {:reply, {:ok, cached}, state}
    end
  end

  @impl true
  def handle_call({:search, query}, _from, state) do
    downcased = String.downcase(query)

    matches =
      state.files
      |> Enum.filter(fn f -> String.contains?(String.downcase(f.path), downcased) end)
      |> Enum.map(fn f -> %{path: f.path} end)

    {:reply, matches, state}
  end

  @impl true
  def handle_call({:grep, pattern, _opts}, _from, state) do
    downcased = String.downcase(pattern)
    max_scan = 200
    max_results = 15

    {matches, new_cache} =
      state.files
      |> Enum.take(max_scan)
      |> Enum.reduce({[], state.file_cache}, fn file, {acc, cache} ->
        if length(acc) >= max_results do
          {acc, cache}
        else
          {contents, cache} = read_or_cache(file.path, state.repo_path, cache)

          case contents do
            nil ->
              {acc, cache}

            text ->
              if String.contains?(String.downcase(text), downcased) do
                snippet = extract_snippet(text, downcased)
                {[%{path: file.path, snippet: snippet} | acc], cache}
              else
                {acc, cache}
              end
          end
        end
      end)

    {:reply, Enum.reverse(matches), %{state | file_cache: new_cache}}
  end

  @impl true
  def handle_call({:analyze, relative_path}, _from, state) do
    case Map.get(state.summary_cache, relative_path) do
      nil ->
        full_path = Path.join(state.repo_path, relative_path)

        case File.read(full_path) do
          {:ok, contents} ->
            case summarize_file(relative_path, contents, state.cost_tracker_pid) do
              {:ok, summary} ->
                new_cache = Map.put(state.summary_cache, relative_path, summary)
                new_file_cache = Map.put(state.file_cache, relative_path, contents)

                new_state = %{state | summary_cache: new_cache, file_cache: new_file_cache}
                {:reply, {:ok, summary}, new_state}

              {:error, reason} ->
                {:reply, {:error, reason}, state}
            end

          {:error, _} ->
            {:reply, {:error, :not_found}, state}
        end

      cached ->
        {:reply, {:ok, cached}, state}
    end
  end

  # --- Private ---

  defp read_or_cache(relative_path, repo_path, cache) do
    case Map.get(cache, relative_path) do
      nil ->
        full_path = Path.join(repo_path, relative_path)

        case File.read(full_path) do
          {:ok, contents} -> {contents, Map.put(cache, relative_path, contents)}
          {:error, _} -> {nil, cache}
        end

      cached ->
        {cached, cache}
    end
  end

  defp extract_snippet(text, downcased_pattern) do
    text
    |> String.split("\n")
    |> Enum.find("", fn line ->
      String.contains?(String.downcase(line), downcased_pattern)
    end)
    |> String.trim()
    |> String.slice(0, 200)
  end

  defp generate_overview(tree_string, stack_string, cost_tracker_pid) do
    system = "You are a code analysis tool. Be specific and reference file paths."

    user_msg =
      "Given this file tree and dependency manifests, describe the project's architecture, " <>
        "tech stack, key modules, and structure in 3-5 paragraphs. Be specific — name " <>
        "directories and files.\n\n## File tree\n#{tree_string}\n\n## #{stack_string}"

    case Client.chat(:fast, system, [%{role: "user", content: user_msg}]) do
      {:ok, %{content: content, usage: usage}} ->
        record_cost(cost_tracker_pid, usage, "System:overview")
        Logger.info("Codebase overview generated successfully.")
        content

      {:error, reason} ->
        Logger.warning("Failed to generate codebase overview: #{inspect(reason)}")

        "Overview generation failed. Personas will work with the file tree and dependency list only."
    end
  end

  defp summarize_file(path, contents, cost_tracker_pid) do
    system = "You are a code analysis tool. Be specific and concise."

    user_msg =
      "Summarize what this file does, its key functions/modules, and how it likely fits " <>
        "into the project. Keep it to 2-3 paragraphs.\n\nFile: #{path}\n\n```\n#{contents}\n```"

    case Client.chat(:fast, system, [%{role: "user", content: user_msg}]) do
      {:ok, %{content: summary, usage: usage}} ->
        record_cost(cost_tracker_pid, usage, "System:analysis")
        {:ok, summary}

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp record_cost(cost_tracker_pid, usage, label) do
    CostTracker.record(
      cost_tracker_pid,
      :fast,
      usage.input_tokens,
      usage.output_tokens,
      label
    )
  end
end
