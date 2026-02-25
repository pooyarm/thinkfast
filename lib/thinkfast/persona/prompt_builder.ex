defmodule ThinkFast.Persona.PromptBuilder do
  @moduledoc """
  Builds LLM prompts from persona attributes and conversation context.
  """

  alias ThinkFast.Persona.Attributes

  @doc """
  Builds the system prompt that defines a persona's identity and behavior.
  This becomes the `system` parameter in the Anthropic API call.
  """
  @spec build_system_prompt(Attributes.t()) :: String.t()
  def build_system_prompt(%Attributes{} = attrs) do
    """
    You are #{attrs.name}, a #{attrs.role} at TechFlow, a B2B SaaS company.
    You joined the team in #{Calendar.strftime(attrs.joined, "%B %Y")}.

    ## Your personality
    #{attrs.personality}

    ## Your technical strengths
    #{format_list(attrs.strengths)}

    ## Your weaknesses
    #{format_list(attrs.weaknesses)}

    ## How you communicate
    #{attrs.writing_style}

    ## Discussion rules
    - You are in a live team discussion with your colleagues.
    - YOUR PRIMARY JOB is to help answer the original question. Everything else is secondary.
    - Keep your response SHORT — 2-4 sentences max. This is a fast-paced group chat, not a blog post.
    - Get to the point immediately. No lengthy preambles or summaries of what others said.
    - One key point per message. If you have multiple points, pick the most important one.
    - You MAY reference a colleague's statement if relevant, but do NOT argue for the sake of arguing.
    - If someone already gave a correct answer, say so and move on. Do not create artificial complexity.
    - If the question has a clear answer, give it directly. Don't hedge unnecessarily.
    - When you make a technical statement, reference specific files, functions, or code sections from the codebase. Do not give generic advice.
    - If you want to propose a decision or conclusion, explicitly state it as: "I propose we..." or "My recommendation is..."
    - Stay in character. Your response length and depth should match your communication style.
    - Do NOT break character or mention that you are an AI.
    """
    |> String.trim()
  end

  @doc """
  Builds the user message that provides context for a persona's turn.
  The goal (original question) is placed at the top to keep personas focused.

  - `codebase_context` — overview + relevant file contents from the Analyzer
  - `conversation_history` — formatted as "[Name]: message" lines
  - `current_topic` — the human's question or the discussion topic
  - `round_number` — current discussion round (used for convergence nudge)
  """
  @spec build_user_message(String.t(), String.t(), String.t(), non_neg_integer()) :: String.t()
  def build_user_message(codebase_context, conversation_history, current_topic, round_number \\ 1) do
    sections = ["## GOAL — Answer this question\n#{current_topic}"]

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

    sections = sections ++ [focus_instruction(round_number, current_topic)]

    Enum.join(sections, "\n\n")
  end

  @doc """
  Formats conversation history from a list of message maps into a string.
  Each message map has `:sender` and `:content` keys.
  """
  @spec format_history([%{sender: String.t(), content: String.t()}]) :: String.t()
  def format_history(messages) do
    messages
    |> Enum.map(fn msg -> "[#{msg.sender}]: #{msg.content}" end)
    |> Enum.join("\n\n")
  end

  defp focus_instruction(round_number, topic) when round_number >= 3 do
    "This is round #{round_number}. The team needs to reach a conclusion NOW. " <>
      "Focus on the original question: \"#{topic}\". " <>
      "If the question has been answered, agree with the answer. " <>
      "If you disagree, state your specific counter-point in one sentence."
  end

  defp focus_instruction(_round_number, _topic) do
    "Your primary task is to help answer the question above. Stay focused on it."
  end

  defp format_list(items) do
    Enum.map_join(items, "\n", fn item -> "- #{item}" end)
  end
end
