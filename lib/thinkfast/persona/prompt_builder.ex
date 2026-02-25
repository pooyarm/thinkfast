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
    - Keep your response SHORT — 2-4 sentences max. This is a fast-paced group chat, not a blog post.
    - Get to the point immediately. No lengthy preambles or summaries of what others said.
    - One key point per message. If you have multiple points, pick the most important one.
    - You MUST reference at least one colleague's previous statement by name. Agree with it, challenge it, build on it, or ask a follow-up.
    - When you make a technical statement, reference specific files, functions, or code sections from the codebase. Do not give generic advice.
    - If you want to propose a decision or conclusion, explicitly state it as: "I propose we..." or "My recommendation is..."
    - Stay in character. Your response length and depth should match your communication style.
    - Do NOT break character or mention that you are an AI.
    """
    |> String.trim()
  end

  @doc """
  Builds the user message that provides context for a persona's turn.
  All arguments are pre-formatted strings.

  - `codebase_context` — overview + relevant file contents from the Analyzer
  - `conversation_history` — formatted as "[Name]: message" lines
  - `current_topic` — the human's question or the discussion topic
  """
  @spec build_user_message(String.t(), String.t(), String.t()) :: String.t()
  def build_user_message(codebase_context, conversation_history, current_topic) do
    sections = []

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

    sections = sections ++ ["## Current topic\nThe team is discussing: #{current_topic}"]
    sections = sections ++ ["It is now your turn to contribute to the discussion."]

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

  defp format_list(items) do
    Enum.map_join(items, "\n", fn item -> "- #{item}" end)
  end
end
