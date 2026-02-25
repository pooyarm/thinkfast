defmodule ThinkFast.Discussion.SpeakerSelector do
  @moduledoc """
  Probabilistically selects which personas speak in a given round,
  based on activity level, per-round random mood, and whether they were mentioned.
  """

  @type persona_info :: {String.t(), pid(), ThinkFast.Persona.t()}
  @type round_context :: %{
          round_number: non_neg_integer(),
          previous_messages: [%{sender: String.t(), content: String.t()}]
        }

  @doc """
  Selects speakers from the given persona states based on probabilistic rules.
  Returns a shuffled list of `{name, pid}` tuples for personas that will speak.
  """
  @spec select_speakers([persona_info()], round_context()) :: [{String.t(), pid()}]
  def select_speakers(persona_states, round_context) do
    persona_states
    |> Enum.filter(fn {name, _pid, state} ->
      prob = speaking_probability(name, state, round_context)
      :rand.uniform() < prob
    end)
    |> Enum.map(fn {name, pid, _state} -> {name, pid} end)
    |> Enum.shuffle()
  end

  defp speaking_probability(name, state, context) do
    attrs = state.attrs
    round_mood = (:rand.uniform() - 0.5) * 0.4
    base = attrs.activity_level + round_mood

    first_round_boost = if context.round_number <= 1, do: 0.2, else: 0.0
    mention_boost = if mentioned?(name, context.previous_messages), do: 0.3, else: 0.0

    confidence_boost =
      if context.round_number >= 3, do: attrs.confidence * 0.15, else: 0.0

    disagreement_boost =
      if length(context.previous_messages) > 3,
        do: attrs.disagreement_tendency * 0.15,
        else: 0.0

    min(
      base + first_round_boost + mention_boost + confidence_boost + disagreement_boost,
      1.0
    )
  end

  defp mentioned?(_name, []), do: false

  defp mentioned?(name, messages) do
    downcased = String.downcase(name)

    Enum.any?(messages, fn msg ->
      String.contains?(String.downcase(msg.content), downcased)
    end)
  end
end
