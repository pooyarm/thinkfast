defmodule ThinkFast.Discussion.Supervisor do
  @moduledoc """
  Manages the lifecycle of a discussion session.
  Wraps a DynamicSupervisor to start/stop all session processes
  (Analyzer, CostTracker, 7 Personas, Orchestrator) as a unit.
  """

  use GenServer

  require Logger

  alias ThinkFast.Codebase.Analyzer
  alias ThinkFast.Cost.Tracker, as: CostTracker
  alias ThinkFast.Persona
  alias ThinkFast.Persona.Attributes
  alias ThinkFast.Discussion.Orchestrator

  @name __MODULE__

  defstruct [:sup_pid, :session]

  def start_link(_opts \\ []) do
    GenServer.start_link(__MODULE__, :ok, name: @name)
  end

  @doc """
  Starts a full session: Analyzer, CostTracker, 7 Personas, Orchestrator.
  Returns `{:ok, session_map}` or `{:error, reason}`.

  ## Options
    - `:debug?` — Enable debug mode for tool-call visibility (default: false)
  """
  def start_session(repo_path, opts \\ []) do
    GenServer.call(@name, {:start_session, repo_path, opts}, 30_000)
  end

  @doc "Terminates all session processes and resets to idle."
  def stop_session do
    GenServer.call(@name, :stop_session)
  end

  @doc "Returns the current session map or `:no_session`."
  def get_session do
    GenServer.call(@name, :get_session)
  end

  # --- Callbacks ---

  @impl true
  def init(:ok) do
    {:ok, sup_pid} = DynamicSupervisor.start_link(strategy: :one_for_one)
    {:ok, %__MODULE__{sup_pid: sup_pid, session: nil}}
  end

  @impl true
  def handle_call({:start_session, repo_path, opts}, _from, %{session: nil} = state) do
    case do_start_session(state.sup_pid, repo_path, opts) do
      {:ok, session} ->
        {:reply, {:ok, session}, %{state | session: session}}

      {:error, reason} ->
        terminate_all_children(state.sup_pid)
        {:reply, {:error, reason}, state}
    end
  end

  @impl true
  def handle_call({:start_session, _repo_path, _opts}, _from, state) do
    {:reply, {:error, :session_already_active}, state}
  end

  @impl true
  def handle_call(:stop_session, _from, %{session: nil} = state) do
    {:reply, :ok, state}
  end

  @impl true
  def handle_call(:stop_session, _from, state) do
    terminate_all_children(state.sup_pid)
    Logger.info("Discussion session stopped")
    {:reply, :ok, %{state | session: nil}}
  end

  @impl true
  def handle_call(:get_session, _from, state) do
    {:reply, state.session || :no_session, state}
  end

  # --- Private ---

  defp do_start_session(sup_pid, repo_path, opts) do
    session_id = Base.encode16(:crypto.strong_rand_bytes(8))
    debug? = Keyword.get(opts, :debug?, false)

    with {:ok, analyzer_pid} <- start_child(sup_pid, {Analyzer, repo_path}),
         {:ok, cost_pid} <- start_child(sup_pid, CostTracker),
         {:ok, personas} <- start_personas(sup_pid),
         {:ok, orch_pid} <- start_child(sup_pid, {Orchestrator, [
           session_id: session_id,
           personas: personas,
           analyzer_pid: analyzer_pid,
           cost_tracker_pid: cost_pid,
           debug?: debug?
         ]}) do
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

  defp terminate_all_children(sup_pid) do
    DynamicSupervisor.which_children(sup_pid)
    |> Enum.each(fn {_, pid, _, _} ->
      DynamicSupervisor.terminate_child(sup_pid, pid)
    end)
  end
end
