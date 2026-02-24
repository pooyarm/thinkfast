defmodule ThinkFast.Persona do
  @moduledoc """
  GenServer representing a single team persona.
  Holds persona attributes and dynamic state (mood, confidence, corrections).
  Produces LLM responses that stay in character.
  """

  use GenServer

  alias ThinkFast.Persona.{Attributes, PromptBuilder}
  alias ThinkFast.LLM.Client

  @respond_timeout 90_000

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
  """
  def respond(pid, conversation_history, codebase_context, current_topic) do
    GenServer.call(pid, {:respond, conversation_history, codebase_context, current_topic}, @respond_timeout)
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
    GenServer.call(pid, :get_state)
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
  def handle_call({:respond, conversation_history, codebase_context, current_topic}, _from, state) do
    system_prompt = build_system_prompt_with_dynamic_state(state)

    user_message =
      PromptBuilder.build_user_message(codebase_context, conversation_history, current_topic)

    result =
      Client.chat(
        state.attrs.model,
        system_prompt,
        [%{role: "user", content: user_message}]
      )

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

  # --- Private ---

  defp build_system_prompt_with_dynamic_state(state) do
    base_prompt = PromptBuilder.build_system_prompt(state.attrs)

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

    if dynamic_sections == [] do
      base_prompt
    else
      base_prompt <> "\n\n## Current state of mind\n" <> Enum.join(dynamic_sections, "\n")
    end
  end

  defp clamp(value, min, max) do
    value |> Kernel.max(min) |> Kernel.min(max)
  end
end
