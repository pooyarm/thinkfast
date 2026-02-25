defmodule ThinkFast.Discussion.Supervisor do
  @moduledoc """
  Manages the lifecycle of discussion sessions.
  Wraps a DynamicSupervisor to start/stop session processes
  (Analyzer, CostTracker, 7 Personas, Orchestrator) as a unit.

  Supports multiple concurrent sessions. Each session is tied to the
  calling process (typically a LiveView) via Process.monitor, so
  sessions are automatically cleaned up when the owner disconnects.
  """

  use GenServer

  require Logger

  alias ThinkFast.Codebase.Analyzer
  alias ThinkFast.Cost.Tracker, as: CostTracker
  alias ThinkFast.Persona
  alias ThinkFast.Persona.Attributes
  alias ThinkFast.Discussion.Orchestrator

  @name __MODULE__

  defstruct [:sup_pid, sessions: %{}]

  def start_link(_opts \\ []) do
    GenServer.start_link(__MODULE__, :ok, name: @name)
  end

  @doc """
  Starts a full session: Analyzer, CostTracker, 7 Personas, Orchestrator.
  Returns `{:ok, session_map}` or `{:error, reason}`.

  The calling process is monitored — if it dies, the session is
  automatically terminated.

  ## Options
    - `:debug?` — Enable debug mode for tool-call visibility (default: false)
  """
  def start_session(repo_path, opts \\ []) do
    GenServer.call(@name, {:start_session, repo_path, opts}, 30_000)
  end

  @doc "Terminates a specific session's processes by session_id."
  def stop_session(session_id) do
    GenServer.call(@name, {:stop_session, session_id})
  end

  @doc "Returns the session map for `session_id`, or `:no_session`."
  def get_session(session_id) do
    GenServer.call(@name, {:get_session, session_id})
  end

  # --- Callbacks ---

  @impl true
  def init(:ok) do
    {:ok, sup_pid} = DynamicSupervisor.start_link(strategy: :one_for_one)
    {:ok, %__MODULE__{sup_pid: sup_pid}}
  end

  @impl true
  def handle_call({:start_session, repo_path, opts}, {caller_pid, _}, state) do
    case do_start_session(state.sup_pid, repo_path, opts) do
      {:ok, session} ->
        ref = Process.monitor(caller_pid)

        entry = %{session: session, owner_ref: ref}
        sessions = Map.put(state.sessions, session.session_id, entry)

        {:reply, {:ok, session}, %{state | sessions: sessions}}

      {:error, reason} ->
        {:reply, {:error, reason}, state}
    end
  end

  @impl true
  def handle_call({:stop_session, session_id}, _from, state) do
    case Map.pop(state.sessions, session_id) do
      {nil, _sessions} ->
        {:reply, :ok, state}

      {entry, remaining} ->
        Process.demonitor(entry.owner_ref, [:flush])
        terminate_session_children(state.sup_pid, entry.session)
        Logger.info("Discussion session #{session_id} stopped")
        {:reply, :ok, %{state | sessions: remaining}}
    end
  end

  @impl true
  def handle_call({:get_session, session_id}, _from, state) do
    case Map.get(state.sessions, session_id) do
      %{session: session} -> {:reply, session, state}
      nil -> {:reply, :no_session, state}
    end
  end

  @impl true
  def handle_info({:DOWN, ref, :process, _pid, _reason}, state) do
    case find_session_by_ref(state.sessions, ref) do
      {session_id, entry} ->
        terminate_session_children(state.sup_pid, entry.session)
        Logger.info("Discussion session #{session_id} auto-cleaned (owner process died)")
        {:noreply, %{state | sessions: Map.delete(state.sessions, session_id)}}

      nil ->
        {:noreply, state}
    end
  end

  @impl true
  def handle_info(_msg, state), do: {:noreply, state}

  # --- Private ---

  defp do_start_session(sup_pid, repo_path, opts) do
    session_id = Base.encode16(:crypto.strong_rand_bytes(8))
    debug? = Keyword.get(opts, :debug?, false)

    with {:ok, cost_pid} <- start_child(sup_pid, CostTracker),
         {:ok, analyzer_pid} <- start_child(sup_pid, {Analyzer, {repo_path, cost_pid}}),
         {:ok, personas} <- start_personas(sup_pid),
         {:ok, orch_pid} <-
           start_child(
             sup_pid,
             {Orchestrator,
              [
                session_id: session_id,
                personas: personas,
                analyzer_pid: analyzer_pid,
                cost_tracker_pid: cost_pid,
                debug?: debug?
              ]}
           ) do
      session = %{
        session_id: session_id,
        analyzer: analyzer_pid,
        cost_tracker: cost_pid,
        personas: personas,
        orchestrator: orch_pid
      }

      Logger.info("Discussion session #{session_id} started for #{repo_path}")
      {:ok, session}
    end
  end

  defp start_personas(sup_pid) do
    results =
      Attributes.all()
      |> Enum.map(fn attrs ->
        case start_child(sup_pid, {Persona, attrs}) do
          {:ok, pid} -> {:ok, {attrs.name, pid}}
          error -> error
        end
      end)

    case Enum.find(results, fn r -> match?({:error, _}, r) end) do
      nil ->
        personas = results |> Enum.map(fn {:ok, pair} -> pair end) |> Map.new()
        {:ok, personas}

      {:error, reason} ->
        {:error, {:persona_start_failed, reason}}
    end
  end

  defp start_child(sup_pid, child_spec) do
    DynamicSupervisor.start_child(sup_pid, child_spec)
  end

  defp terminate_session_children(sup_pid, session) do
    pids = [
      session.analyzer,
      session.cost_tracker,
      session.orchestrator
      | Map.values(session.personas)
    ]

    Enum.each(pids, fn pid ->
      DynamicSupervisor.terminate_child(sup_pid, pid)
    end)
  end

  defp find_session_by_ref(sessions, ref) do
    Enum.find_value(sessions, fn {session_id, entry} ->
      if entry.owner_ref == ref, do: {session_id, entry}
    end)
  end
end
