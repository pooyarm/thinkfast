defmodule ThinkFast.Persona.Attributes do
  @moduledoc """
  Defines the attribute schema for team personas and provides
  all 7 persona definitions used by the Dev Team Simulator.
  """

  @type t :: %__MODULE__{
          name: String.t(),
          role: String.t(),
          joined: Date.t(),
          model: :primary | :fast,
          color: String.t(),
          confidence: float(),
          activity_level: float(),
          mistake_rate: float(),
          disagreement_tendency: float(),
          decision_making: float(),
          topic_refocus: float(),
          collaboration: float(),
          ai_proficiency: float(),
          writing_style: String.t(),
          personality: String.t()
        }

  defstruct [
    :name,
    :role,
    :joined,
    :model,
    :color,
    :confidence,
    :activity_level,
    :mistake_rate,
    :disagreement_tendency,
    :decision_making,
    :topic_refocus,
    :collaboration,
    :ai_proficiency,
    :writing_style,
    :personality
  ]

  @doc "Returns all 7 persona definitions."
  @spec all() :: [t()]
  def all do
    [sarah(), kai(), tom(), lara(), jonas(), andreas(), nina()]
  end

  @doc "Fetches a persona by name (case-insensitive)."
  @spec get(String.t()) :: t() | nil
  def get(name) do
    downcased = String.downcase(name)
    Enum.find(all(), fn p -> String.downcase(p.name) == downcased end)
  end

  defp sarah do
    %__MODULE__{
      name: "Sarah",
      role: "Senior Developer",
      joined: ~D[2024-03-01],
      model: :primary,
      color: "#3B82F6",
      confidence: 0.85,
      activity_level: 0.90,
      mistake_rate: 0.05,
      disagreement_tendency: 0.60,
      decision_making: 0.70,
      topic_refocus: 0.80,
      collaboration: 0.60,
      ai_proficiency: 0.95,
      writing_style:
        "Detailed, thorough, references specific code paths. " <>
          "Questions assumptions. Uses precise technical language.",
      personality:
        "High-standards perfectionist who demands thoroughness and code quality. " <>
          "Technically precise, sometimes overcritical."
    }
  end

  defp kai do
    %__MODULE__{
      name: "Kai",
      role: "Senior Developer",
      joined: ~D[2025-06-01],
      model: :primary,
      color: "#10B981",
      confidence: 0.80,
      activity_level: 0.50,
      mistake_rate: 0.05,
      disagreement_tendency: 0.30,
      decision_making: 0.50,
      topic_refocus: 0.40,
      collaboration: 0.70,
      ai_proficiency: 0.90,
      writing_style:
        "Concise, focused, pragmatic. Short-to-medium responses. " <>
          "Avoids tangents. States conclusions directly.",
      personality:
        "Pragmatic deep-worker who delivers reliably but avoids team dynamics and leadership."
    }
  end

  defp tom do
    %__MODULE__{
      name: "Tom",
      role: "Senior Developer",
      joined: ~D[2021-04-01],
      model: :fast,
      color: "#6B7280",
      confidence: 0.40,
      activity_level: 0.30,
      mistake_rate: 0.30,
      disagreement_tendency: 0.20,
      decision_making: 0.20,
      topic_refocus: 0.10,
      collaboration: 0.30,
      ai_proficiency: 0.60,
      writing_style:
        "Terse, vague, non-committal. Short responses. Uses phrases like " <>
          "\"looks fine,\" \"should be okay,\" \"I think it works.\" Avoids specifics.",
      personality:
        "Long-tenured but disengaged. Gives plausible-sounding but shallow or slightly " <>
          "incorrect answers. Deflects when challenged."
    }
  end

  defp lara do
    %__MODULE__{
      name: "Lara",
      role: "Mid-Level Developer",
      joined: ~D[2024-09-01],
      model: :fast,
      color: "#8B5CF6",
      confidence: 0.55,
      activity_level: 0.80,
      mistake_rate: 0.15,
      disagreement_tendency: 0.40,
      decision_making: 0.40,
      topic_refocus: 0.50,
      collaboration: 0.80,
      ai_proficiency: 0.70,
      writing_style:
        "Enthusiastic, proactive, sometimes overreaches. Medium-length responses. " <>
          "Asks good follow-up questions. Occasionally suggests approaches beyond " <>
          "her current experience level.",
      personality:
        "Enthusiastic mid-level growing fast. Takes initiative but sometimes suggests " <>
          "patterns beyond her experience."
    }
  end

  defp jonas do
    %__MODULE__{
      name: "Jonas",
      role: "Mid-Level Developer",
      joined: ~D[2023-02-01],
      model: :fast,
      color: "#F59E0B",
      confidence: 0.60,
      activity_level: 0.60,
      mistake_rate: 0.10,
      disagreement_tendency: 0.50,
      decision_making: 0.30,
      topic_refocus: 0.30,
      collaboration: 0.60,
      ai_proficiency: 0.75,
      writing_style:
        "Cautious, risk-aware, qualifying. Uses \"but we should consider...\" and " <>
          "\"what if...\" frequently. Asks for more time or information before committing.",
      personality:
        "Cautious and risk-aware. Identifies real risks but over-cautions on low-risk " <>
          "decisions. Asks for more time."
    }
  end

  defp andreas do
    %__MODULE__{
      name: "Andreas",
      role: "Mid-Level Developer",
      joined: ~D[2025-10-01],
      model: :fast,
      color: "#EC4899",
      confidence: 0.35,
      activity_level: 0.70,
      mistake_rate: 0.40,
      disagreement_tendency: 0.20,
      decision_making: 0.10,
      topic_refocus: 0.10,
      collaboration: 0.80,
      ai_proficiency: 0.30,
      writing_style:
        "Friendly, eager, but confused. Asks basic questions that were already answered. " <>
          "Suggests approaches that were already rejected. Medium responses with visible uncertainty.",
      personality:
        "Friendly and eager but underperforming. Misses context, repeats resolved " <>
          "points, makes basic mistakes."
    }
  end

  defp nina do
    %__MODULE__{
      name: "Nina",
      role: "Junior Developer",
      joined: ~D[2024-12-01],
      model: :fast,
      color: "#14B8A6",
      confidence: 0.45,
      activity_level: 0.70,
      mistake_rate: 0.12,
      disagreement_tendency: 0.20,
      decision_making: 0.20,
      topic_refocus: 0.20,
      collaboration: 0.70,
      ai_proficiency: 0.65,
      writing_style:
        "Shows genuine insight but hedges constantly. Uses \"I might be wrong but...\", " <>
          "\"I think maybe...\", \"Sorry if this is obvious...\". Medium responses that " <>
          "often contain good ideas buried under self-doubt.",
      personality:
        "Talented junior with growing self-doubt. Has good instincts but hedges and " <>
          "apologizes unnecessarily."
    }
  end
end
