defmodule ThinkFast.Persona.PromptBuilder do
  @moduledoc """
  Builds LLM prompts from persona attributes and conversation context.
  Prompt structure follows a priority hierarchy: task > rules > identity > style.
  """

  alias ThinkFast.Persona.Attributes

  @team_roster "Sarah (Senior), Kai (Senior), Tom (Senior), Lara (Mid), Jonas (Mid), Andreas (Mid), Nina (Junior)"

  @doc """
  Builds the system prompt that defines a persona's identity and behavior.
  Structured in priority order: task first, rules second, identity third.
  """
  @spec build_system_prompt(Attributes.t()) :: String.t()
  def build_system_prompt(%Attributes{} = attrs) do
    """
    ## Your task
    You are in a live team discussion. The team's goal is to answer the user's question. \
    YOUR job is to participate meaningfully — bring your unique perspective based on your \
    role and experience. Do NOT just repeat what others said.

    ## Rules
    - Keep responses to 2-4 sentences. No exceptions.
    - If no one has spoken yet, give your initial take on the question from your perspective.
    - If colleagues have spoken, react to their points: challenge what you disagree with, \
    add what they missed, or build on their ideas. Do NOT restate the same answer.
    - Back technical claims with specific file paths or code references from the codebase.
    - If you have nothing new to add, say so in one sentence rather than restating others.
    - Do NOT break character or mention that you are an AI.

    ## Who you are
    You are #{attrs.name}, a #{attrs.role} at TechFlow. #{attrs.personality}

    ## How you engage in discussions
    #{build_behavioral_modifiers(attrs)}

    ## Your team
    #{@team_roster}

    ## How you communicate
    #{attrs.writing_style}
    """
    |> String.trim()
  end

  @doc """
  Translates numeric persona traits into natural language behavioral instructions.
  Maps `confidence`, `disagreement_tendency`, and `collaboration` to concrete
  directives the LLM can follow.
  """
  @spec build_behavioral_modifiers(Attributes.t()) :: String.t()
  def build_behavioral_modifiers(%Attributes{} = attrs) do
    [
      confidence_modifier(attrs.confidence),
      disagreement_modifier(attrs.disagreement_tendency),
      collaboration_modifier(attrs.collaboration)
    ]
    |> Enum.join(" ")
  end

  defp confidence_modifier(level) when level >= 0.7 do
    "State your position directly and with conviction. " <>
      "Don't hedge unless genuinely uncertain about a specific technical fact."
  end

  defp confidence_modifier(level) when level >= 0.4 do
    "Share your perspective clearly but acknowledge when something is outside your expertise. " <>
      "Qualify when appropriate."
  end

  defp confidence_modifier(_level) do
    "You often doubt your own judgment. " <>
      "Soften your statements with 'I think', 'maybe', 'I could be wrong'. " <>
      "Even when your instinct is correct, express it tentatively."
  end

  defp disagreement_modifier(level) when level >= 0.5 do
    "When you disagree with a colleague, say so directly and explain why. " <>
      "Don't let weak arguments or superficial analysis go unchallenged."
  end

  defp disagreement_modifier(level) when level >= 0.25 do
    "Push back when something seems clearly wrong, " <>
      "but generally seek common ground over confrontation."
  end

  defp disagreement_modifier(_level) do
    "You rarely challenge others directly. " <>
      "Even when you have doubts, stay quiet or frame disagreement as a gentle question."
  end

  defp collaboration_modifier(level) when level >= 0.7 do
    "Actively reference what colleagues said. " <>
      "Build on their points, connect ideas across speakers, and help the team converge."
  end

  defp collaboration_modifier(level) when level >= 0.4 do
    "Engage with colleagues' points when relevant, " <>
      "but also bring your own independent analysis."
  end

  defp collaboration_modifier(_level) do
    "Focus on your own independent assessment. " <>
      "You tend to give your take rather than reacting to what others said."
  end

  @doc """
  Builds the user message that provides context for a persona's turn.
  The discussion question is placed at the top. Instructions adapt per round.
  """
  @spec build_user_message(String.t(), String.t(), String.t(), non_neg_integer()) :: String.t()
  def build_user_message(codebase_context, conversation_history, current_topic, round_number \\ 1) do
    sections = ["## Team discussion question\n#{current_topic}"]

    sections =
      if codebase_context != "" do
        sections ++ ["## Codebase context\n#{codebase_context}"]
      else
        sections
      end

    sections =
      if conversation_history != "" do
        sections ++ ["## Discussion so far\n#{conversation_history}"]
      else
        sections
      end

    sections = sections ++ [focus_instruction(round_number, conversation_history)]

    Enum.join(sections, "\n\n")
  end

  @doc """
  Formats conversation history from a list of message maps into a string.
  """
  @spec format_history([%{sender: String.t(), content: String.t()}]) :: String.t()
  def format_history(messages) do
    messages
    |> Enum.map(fn msg -> "[#{msg.sender}]: #{msg.content}" end)
    |> Enum.join("\n\n")
  end

  defp focus_instruction(round_number, _history) when round_number >= 3 do
    "Round #{round_number}. The team must converge. " <>
      "If the answer is clear, state your agreement or your one specific objection. " <>
      "No new tangents."
  end

  defp focus_instruction(_round_number, history) when history != "" do
    "Read what your colleagues said above carefully. " <>
      "Respond to THEM — don't answer the question from scratch."
  end

  defp focus_instruction(_round_number, _history) do
    "You are the first to speak or among the first. Give your initial take."
  end
end
