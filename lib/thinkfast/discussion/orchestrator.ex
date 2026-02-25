defmodule ThinkFast.Discussion.Orchestrator do
  @moduledoc """
  Coordinates multi-round discussions between personas.
  Runs the discussion loop in a background Task so it stays responsive
  to human interruption messages from LiveView.
  Broadcasts events via Phoenix.PubSub on a session-specific topic.
  """

  use GenServer

  require Logger

  alias ThinkFast.Persona
  alias ThinkFast.Persona.PromptBuilder
  alias ThinkFast.Codebase.Analyzer
  alias ThinkFast.Cost.Tracker, as: CostTracker
  alias ThinkFast.Discussion.{SpeakerSelector, Convergence}

  @max_rounds 5
  @pubsub Thinkfast.PubSub
  @call_timeout 15_000

  defstruct [
    :personas,
    :analyzer_pid,
    :cost_tracker_pid,
    :session_id,
    :discussion_task,
    :current_topic,
    messages: [],
    rounds: [],
    current_round: 0,
    status: :idle,
    round_summary_cache: nil,
    debug?: false
  ]

  # --- Public API ---

  def start_link(opts) do
    {gen_opts, init_opts} = Keyword.split(opts, [:name])
    GenServer.start_link(__MODULE__, init_opts, gen_opts)
  end

  @doc "Sends a human message. Starts a discussion if idle, or injects mid-round."
  def human_message(pid, content) do
    GenServer.cast(pid, {:human_message, content})
  end

  @doc "Returns the full message history."
  def get_messages(pid) do
    GenServer.call(pid, :get_messages)
  end

  @doc "Returns the current status atom."
  def get_status(pid) do
    GenServer.call(pid, :get_status)
  end

  # Internal API used by the discussion Task
  @doc false
  def add_message(pid, message) do
    GenServer.cast(pid, {:add_message, message})
  end

  @doc false
  def get_current_messages(pid) do
    GenServer.call(pid, :get_messages, @call_timeout)
  end

  @doc false
  def get_current_round_messages(pid) do
    GenServer.call(pid, :get_current_round_messages, @call_timeout)
  end

  @doc false
  def start_new_round(pid) do
    GenServer.call(pid, :start_new_round, @call_timeout)
  end

  @doc false
  def set_status(pid, status) do
    GenServer.cast(pid, {:set_status, status})
  end

  @doc false
  def set_round_summary(pid, summary) do
    GenServer.cast(pid, {:set_round_summary, summary})
  end

  # --- Callbacks ---

  @impl true
  def init(opts) do
    state = %__MODULE__{
      session_id: Keyword.fetch!(opts, :session_id),
      personas: Keyword.fetch!(opts, :personas),
      analyzer_pid: Keyword.fetch!(opts, :analyzer_pid),
      cost_tracker_pid: Keyword.fetch!(opts, :cost_tracker_pid),
      debug?: Keyword.get(opts, :debug?, false)
    }

    {:ok, state}
  end

  @impl true
  def handle_cast({:human_message, content}, %{status: :idle} = state) do
    msg = %{
      sender: "Human",
      content: content,
      type: :human,
      timestamp: DateTime.utc_now()
    }

    new_messages = state.messages ++ [msg]
    notify(state.session_id, {:new_message, msg})

    new_state = %{
      state
      | messages: new_messages,
        rounds: [[]],
        current_round: 0,
        current_topic: content,
        round_summary_cache: nil
    }

    task = spawn_discussion_task(new_state)
    {:noreply, %{new_state | status: :discussing, discussion_task: task}}
  end

  @impl true
  def handle_cast({:human_message, content}, %{status: :discussing} = state) do
    msg = %{
      sender: "Human",
      content: content,
      type: :human,
      timestamp: DateTime.utc_now()
    }

    new_messages = state.messages ++ [msg]
    new_rounds = append_to_current_round(state.rounds, msg)
    notify(state.session_id, {:new_message, msg})

    {:noreply, %{state | messages: new_messages, rounds: new_rounds}}
  end

  @impl true
  def handle_cast({:add_message, msg}, state) do
    new_messages = state.messages ++ [msg]
    new_rounds = append_to_current_round(state.rounds, msg)
    notify(state.session_id, {:new_message, msg})
    {:noreply, %{state | messages: new_messages, rounds: new_rounds}}
  end

  @impl true
  def handle_cast({:set_status, status}, state) do
    {:noreply, %{state | status: status}}
  end

  @impl true
  def handle_cast({:set_round_summary, summary}, state) do
    {:noreply, %{state | round_summary_cache: summary}}
  end

  @impl true
  def handle_call(:get_messages, _from, state) do
    {:reply, state.messages, state}
  end

  @impl true
  def handle_call(:get_status, _from, state) do
    {:reply, state.status, state}
  end

  @impl true
  def handle_call(:get_current_round_messages, _from, state) do
    current = List.last(state.rounds) || []
    {:reply, current, state}
  end

  @impl true
  def handle_call(:start_new_round, _from, state) do
    new_round_num = state.current_round + 1
    new_rounds = state.rounds ++ [[]]
    {:reply, new_round_num, %{state | current_round: new_round_num, rounds: new_rounds}}
  end

  @impl true
  def handle_info({:task_done, result}, state) do
    notify(state.session_id, {:discussion_complete, result})
    {:noreply, %{state | status: :idle, discussion_task: nil}}
  end

  @impl true
  def handle_info({:DOWN, ref, :process, _pid, :normal}, state) do
    if match?({_, ^ref}, state.discussion_task) do
      {:noreply, state}
    else
      {:noreply, state}
    end
  end

  @impl true
  def handle_info({:DOWN, ref, :process, _pid, reason}, state) do
    if match?({_, ^ref}, state.discussion_task) do
      Logger.error("Discussion task crashed: #{inspect(reason)}")
      notify(state.session_id, {:discussion_complete, {:error, reason}})
      {:noreply, %{state | status: :idle, discussion_task: nil}}
    else
      {:noreply, state}
    end
  end

  @impl true
  def handle_info(_msg, state), do: {:noreply, state}

  # --- Private ---

  defp spawn_discussion_task(state) do
    orchestrator = self()
    personas = state.personas
    analyzer_pid = state.analyzer_pid
    cost_tracker_pid = state.cost_tracker_pid
    topic = state.current_topic
    session_id = state.session_id
    debug? = state.debug?

    {pid, ref} =
      spawn_monitor(fn ->
        try do
          run_discussion_loop(
            orchestrator,
            personas,
            analyzer_pid,
            cost_tracker_pid,
            topic,
            session_id,
            debug?
          )
        catch
          kind, reason ->
            Logger.error(
              "Discussion loop failed: #{Exception.format(kind, reason, __STACKTRACE__)}"
            )

            error_msg = %{
              sender: "System",
              content:
                "The discussion encountered an unexpected error and had to stop. " <>
                  "You can send another message to start a new discussion.",
              type: :system,
              timestamp: DateTime.utc_now()
            }

            add_message(orchestrator, error_msg)
            send(orchestrator, {:task_done, {:error, reason}})
        end
      end)

    {pid, ref}
  end

  defp run_discussion_loop(
         orchestrator,
         personas,
         analyzer_pid,
         cost_tracker_pid,
         topic,
         session_id,
         debug?
       ) do
    round_number = start_new_round(orchestrator)

    Logger.info("Starting discussion round #{round_number}")

    persona_states = get_persona_states(personas)
    previous_messages = get_current_messages(orchestrator)

    round_context = %{
      round_number: round_number,
      previous_messages: previous_messages
    }

    speakers = SpeakerSelector.select_speakers(persona_states, round_context)

    if speakers == [] do
      Logger.warning("No speakers selected for round #{round_number}, forcing at least Sarah")
      speakers = [{"Sarah", Map.get(personas, "Sarah")}]

      run_speakers(
        orchestrator,
        speakers,
        analyzer_pid,
        cost_tracker_pid,
        topic,
        session_id,
        round_number,
        debug?
      )
    else
      Logger.info(
        "Round #{round_number} speakers: #{speakers |> Enum.map(&elem(&1, 0)) |> Enum.join(", ")}"
      )

      run_speakers(
        orchestrator,
        speakers,
        analyzer_pid,
        cost_tracker_pid,
        topic,
        session_id,
        round_number,
        debug?
      )
    end

    round_messages = get_current_round_messages(orchestrator)
    agent_messages = Enum.filter(round_messages, fn m -> m.type == :agent end)

    notify(session_id, {:round_complete, round_number})

    convergence_result =
      Convergence.check(agent_messages, round_number, @max_rounds, topic, cost_tracker_pid)

    cost_info = CostTracker.get_cost(cost_tracker_pid)
    notify(session_id, {:cost_updated, cost_info})

    case convergence_result do
      :continue ->
        run_discussion_loop(
          orchestrator,
          personas,
          analyzer_pid,
          cost_tracker_pid,
          topic,
          session_id,
          debug?
        )

      {:converged, summary} ->
        system_msg = %{
          sender: "System",
          content: summary,
          type: :system,
          timestamp: DateTime.utc_now()
        }

        add_message(orchestrator, system_msg)
        set_status(orchestrator, :idle)
        send(orchestrator, {:task_done, {:converged, summary}})

      {:max_rounds, summary} ->
        system_msg = %{
          sender: "System",
          content: summary,
          type: :system,
          timestamp: DateTime.utc_now()
        }

        add_message(orchestrator, system_msg)
        set_status(orchestrator, :idle)
        send(orchestrator, {:task_done, {:max_rounds, summary}})
    end
  end

  defp run_speakers(
         orchestrator,
         speakers,
         analyzer_pid,
         cost_tracker_pid,
         topic,
         session_id,
         round_number,
         debug?
       ) do
    notify_fn =
      if debug? do
        fn event -> notify(session_id, {:debug, event}) end
      else
        nil
      end

    Enum.each(speakers, fn {name, persona_pid} ->
      notify(session_id, {:typing, name})

      try do
        persona_state = Persona.get_state(persona_pid)
        messages = get_current_messages(orchestrator)

        history_string = build_history_string(messages, round_number)

        codebase_context =
          build_codebase_context(analyzer_pid, persona_state.attrs.ai_proficiency)

        case Persona.respond(persona_pid, history_string, codebase_context, topic,
               analyzer_pid: analyzer_pid,
               notify_fn: notify_fn,
               round_number: round_number
             ) do
          {:ok, %{content: content, usage: usage}} ->
            CostTracker.record(
              cost_tracker_pid,
              persona_state.attrs.model,
              usage.input_tokens,
              usage.output_tokens,
              name
            )

            cost_info = CostTracker.get_cost(cost_tracker_pid)
            notify(session_id, {:cost_updated, cost_info})

            if content != nil and String.trim(content) != "" do
              msg = %{sender: name, content: content, type: :agent, timestamp: DateTime.utc_now()}
              add_message(orchestrator, msg)
            else
              Logger.info("#{name} returned empty response, skipping")
            end

          {:error, reason} ->
            Logger.warning("#{name} failed to respond: #{inspect(reason)}")

            error_msg = %{
              sender: "System",
              content:
                "#{name} couldn't respond this round (#{format_error(reason)}). Discussion continues.",
              type: :system,
              timestamp: DateTime.utc_now()
            }

            add_message(orchestrator, error_msg)
        end
      catch
        kind, reason ->
          Logger.warning(
            "#{name} failed unexpectedly: #{Exception.format(kind, reason, __STACKTRACE__)}"
          )

          error_msg = %{
            sender: "System",
            content:
              "#{name} encountered an error and couldn't respond this round. Discussion continues.",
            type: :system,
            timestamp: DateTime.utc_now()
          }

          add_message(orchestrator, error_msg)
      end
    end)
  end

  defp build_history_string(messages, round_number) when round_number <= 2 do
    PromptBuilder.format_history(messages)
  end

  defp build_history_string(messages, _round_number) do
    recent_count = min(length(messages), 14)
    recent = Enum.take(messages, -recent_count)
    PromptBuilder.format_history(recent)
  end

  defp build_codebase_context(analyzer_pid, ai_proficiency) do
    case Analyzer.get_overview(analyzer_pid) do
      {:ok, overview} when ai_proficiency >= 0.8 ->
        overview

      {:ok, overview} when ai_proficiency >= 0.5 ->
        overview
        |> String.split("## Architecture overview")
        |> hd()
        |> String.trim()

      {:ok, overview} ->
        overview
        |> String.split("## Architecture overview")
        |> hd()
        |> String.split("## Tech Stack")
        |> hd()
        |> String.trim()

      {:loading, partial} ->
        partial
    end
  end

  defp get_persona_states(personas) do
    Enum.map(personas, fn {name, pid} ->
      state = Persona.get_state(pid)
      {name, pid, state}
    end)
  end

  defp append_to_current_round([], msg), do: [[msg]]

  defp append_to_current_round(rounds, msg) do
    {last, rest} = List.pop_at(rounds, -1)
    rest ++ [last ++ [msg]]
  end

  defp notify(session_id, event) do
    Phoenix.PubSub.broadcast(@pubsub, "discussion:#{session_id}", {:orchestrator, event})
  end

  defp format_error(:timeout), do: "API timeout"
  defp format_error(:rate_limited), do: "rate limited"
  defp format_error(:unauthorized), do: "API key issue"
  defp format_error(:network_error), do: "network error"
  defp format_error(reason), do: inspect(reason)
end
