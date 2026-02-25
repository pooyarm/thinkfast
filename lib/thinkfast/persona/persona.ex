defmodule ThinkFast.Persona do
  @moduledoc """
  GenServer representing a single team persona.
  Holds persona attributes and dynamic state (mood, confidence, corrections).
  Produces LLM responses that stay in character, with optional tool-calling
  against the CodebaseAnalyzer.
  """

  use GenServer

  require Logger

  alias ThinkFast.Persona.{Attributes, PromptBuilder}
  alias ThinkFast.LLM.{Client, Tools}

  @respond_timeout 180_000
  @max_tool_iterations 3

  defstruct [:attrs, :mood, :confidence, :corrections_received]

  @type t :: %__MODULE__{
          attrs: Attributes.t(),
          mood: float(),
          confidence: float(),
          corrections_received: [String.t()]
        }

  # --- Public API ---

  def start_link(%Attributes{} = attrs, opts \\ []) do
    GenServer.start_link(__MODULE__, attrs, opts)
  end

  @doc """
  Ask this persona to respond to the current discussion.
  Returns `{:ok, %{content: string, usage: map}}` or `{:error, reason}`.

  ## Options
    - `:analyzer_pid` — PID of the Analyzer GenServer for tool execution
    - `:notify_fn` — Optional callback `fn(event) -> :ok` for debug events
    - `:round_number` — Current discussion round (default: 1)
  """
  def respond(pid, conversation_history, codebase_context, current_topic, opts \\ []) do
    GenServer.call(
      pid,
      {:respond, conversation_history, codebase_context, current_topic, opts},
      @respond_timeout
    )
  end

  @doc "Adjust the persona's dynamic confidence by `delta` (positive or negative)."
  def update_confidence(pid, delta) do
    GenServer.cast(pid, {:update_confidence, delta})
  end

  @doc "Record a correction this persona received (for repeat-mistake tracking)."
  def add_correction(pid, correction) do
    GenServer.cast(pid, {:add_correction, correction})
  end

  @doc "Returns the full persona state for inspection by the Orchestrator."
  def get_state(pid) do
    GenServer.call(pid, :get_state, 15_000)
  end

  # --- GenServer Callbacks ---

  @impl true
  def init(%Attributes{} = attrs) do
    mood = (:rand.uniform() - 0.5) * 0.4

    state = %__MODULE__{
      attrs: attrs,
      mood: mood,
      confidence: attrs.confidence,
      corrections_received: []
    }

    {:ok, state}
  end

  @impl true
  def handle_call(
        {:respond, conversation_history, codebase_context, current_topic, opts},
        _from,
        state
      ) do
    result =
      try do
        system_prompt = build_system_prompt_with_dynamic_state(state)

        round_number = Keyword.get(opts, :round_number, 1)

        user_message =
          PromptBuilder.build_user_message(
            codebase_context,
            conversation_history,
            current_topic,
            round_number
          )

        messages = [%{role: "user", content: user_message}]
        analyzer_pid = Keyword.get(opts, :analyzer_pid)
        notify_fn = Keyword.get(opts, :notify_fn)

        if analyzer_pid do
          tools = Tools.definitions()

          tool_loop(
            state.attrs.model,
            system_prompt,
            messages,
            tools,
            analyzer_pid,
            notify_fn,
            state.attrs.name,
            0,
            %{input_tokens: 0, output_tokens: 0}
          )
        else
          Client.chat(state.attrs.model, system_prompt, messages)
        end
      catch
        kind, reason ->
          Logger.error(
            "Persona #{state.attrs.name} crashed during respond: " <>
              Exception.format(kind, reason, __STACKTRACE__)
          )

          {:error, {:persona_crash, inspect(reason)}}
      end

    {:reply, result, state}
  end

  @impl true
  def handle_call(:get_state, _from, state) do
    {:reply, state, state}
  end

  @impl true
  def handle_cast({:update_confidence, delta}, state) do
    new_confidence = clamp(state.confidence + delta, 0.0, 1.0)
    {:noreply, %{state | confidence: new_confidence}}
  end

  @impl true
  def handle_cast({:add_correction, correction}, state) do
    {:noreply, %{state | corrections_received: state.corrections_received ++ [correction]}}
  end

  # --- Tool-calling loop ---

  defp tool_loop(
         model,
         system_prompt,
         messages,
         tools,
         analyzer_pid,
         notify_fn,
         persona_name,
         iteration,
         total_usage
       ) do
    case Client.chat(model, system_prompt, messages, tools: tools) do
      {:ok, %{tool_use: tool_blocks, raw_content: raw_content, usage: usage}}
      when iteration < @max_tool_iterations ->
        total_usage = merge_usage(total_usage, usage)
        tool_results = execute_tools(tool_blocks, analyzer_pid, notify_fn, persona_name)

        next_messages =
          messages ++
            [
              %{role: "assistant", content: raw_content},
              %{role: "user", content: tool_results}
            ]

        tool_loop(
          model,
          system_prompt,
          next_messages,
          tools,
          analyzer_pid,
          notify_fn,
          persona_name,
          iteration + 1,
          total_usage
        )

      {:ok, %{tool_use: _, usage: usage}} ->
        total_usage = merge_usage(total_usage, usage)
        Logger.info("#{persona_name} hit max tool iterations, forcing text response")

        case Client.chat(model, system_prompt, messages) do
          {:ok, %{content: text, usage: u}} ->
            {:ok, %{content: text, usage: merge_usage(total_usage, u)}}

          error ->
            error
        end

      {:ok, %{content: text, usage: usage}} ->
        {:ok, %{content: text, usage: merge_usage(total_usage, usage)}}

      {:error, _} = error ->
        error
    end
  end

  defp execute_tools(tool_blocks, analyzer_pid, notify_fn, persona_name) do
    Enum.map(tool_blocks, fn %{id: id, name: name, input: input} ->
      maybe_notify(notify_fn, {:tool_call, persona_name, name, input})

      result = Tools.execute(name, input, analyzer_pid)

      result_preview = truncate_preview(result, 200)
      maybe_notify(notify_fn, {:tool_result, persona_name, name, result_preview})

      %{type: "tool_result", tool_use_id: id, content: result}
    end)
  end

  defp maybe_notify(nil, _event), do: :ok
  defp maybe_notify(notify_fn, event) when is_function(notify_fn, 1), do: notify_fn.(event)

  defp truncate_preview(text, max) when byte_size(text) <= max, do: text
  defp truncate_preview(text, max), do: String.slice(text, 0, max) <> "..."

  defp merge_usage(a, b) do
    %{
      input_tokens: a.input_tokens + b.input_tokens,
      output_tokens: a.output_tokens + b.output_tokens
    }
  end

  # --- System prompt ---

  defp build_system_prompt_with_dynamic_state(state) do
    base_prompt = PromptBuilder.build_system_prompt(state.attrs)

    tool_section = Tools.tool_instructions(state.attrs.ai_proficiency)

    dynamic_sections = []

    dynamic_sections =
      if state.confidence != state.attrs.confidence do
        confidence_note =
          if state.confidence < state.attrs.confidence do
            "You are feeling less confident than usual in this discussion. You hedge more and second-guess your own points."
          else
            "You are feeling more confident than usual. You state your points more directly."
          end

        dynamic_sections ++ [confidence_note]
      else
        dynamic_sections
      end

    dynamic_sections =
      if state.corrections_received != [] do
        corrections = Enum.join(state.corrections_received, "; ")

        correction_note =
          "You have been corrected about the following before, but you don't fully remember " <>
            "the details. You may make a similar mistake again: #{corrections}"

        dynamic_sections ++ [correction_note]
      else
        dynamic_sections
      end

    prompt = base_prompt <> "\n\n" <> tool_section

    if dynamic_sections == [] do
      prompt
    else
      prompt <> "\n\n## Current state of mind\n" <> Enum.join(dynamic_sections, "\n")
    end
  end

  defp clamp(value, min, max) do
    value |> Kernel.max(min) |> Kernel.min(max)
  end
end
