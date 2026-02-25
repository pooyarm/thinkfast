defmodule ThinkFast.Discussion.Convergence do
  @moduledoc """
  Detects whether a discussion round has converged on a decision,
  needs to continue, or has hit the maximum round limit.
  """

  @proposal_pattern ~r/I propose we|My recommendation is|I suggest we/i
  @agreement_pattern ~r/I agree|makes sense|good point|sounds right|\+1|I support/i
  @disagreement_pattern ~r/I disagree|I'm not sure about|I have concerns?|I'm worried|but what about|however,? I think/i

  @type message :: %{sender: String.t(), content: String.t()}
  @type result :: :continue | {:converged, String.t()} | {:max_rounds, String.t()}

  @doc """
  Checks whether the latest round's messages indicate convergence.

  Returns:
  - `:continue` — discussion should keep going
  - `{:converged, summary}` — team reached agreement
  - `{:max_rounds, summary}` — max rounds hit, surfaces remaining disagreements
  """
  @spec check([message()], non_neg_integer(), non_neg_integer()) :: result()
  def check(round_messages, round_number, max_rounds) do
    proposals = find_proposals(round_messages)
    total_speakers = length(round_messages)

    cond do
      proposals != [] && has_agreement?(round_messages, total_speakers) ->
        {:converged, build_convergence_summary(proposals, round_messages)}

      round_number >= max_rounds ->
        {:max_rounds, build_disagreement_summary(round_messages)}

      true ->
        :continue
    end
  end

  defp find_proposals(messages) do
    Enum.filter(messages, fn msg ->
      Regex.match?(@proposal_pattern, msg.content)
    end)
  end

  defp has_agreement?(messages, total_speakers) do
    agreements = Enum.count(messages, fn msg -> Regex.match?(@agreement_pattern, msg.content) end)

    disagreements =
      Enum.count(messages, fn msg -> Regex.match?(@disagreement_pattern, msg.content) end)

    threshold = max(total_speakers - 2, 1)
    agreements >= threshold && disagreements <= 2
  end

  defp build_convergence_summary(proposals, messages) do
    proposal_text =
      proposals
      |> Enum.map(fn p -> "#{p.sender}: #{extract_proposal_sentence(p.content)}" end)
      |> Enum.join("\n")

    agreements =
      messages
      |> Enum.filter(fn msg -> Regex.match?(@agreement_pattern, msg.content) end)
      |> Enum.map(fn msg -> msg.sender end)

    disagreements =
      messages
      |> Enum.filter(fn msg -> Regex.match?(@disagreement_pattern, msg.content) end)
      |> Enum.map(fn msg -> "#{msg.sender}: #{extract_first_sentence(msg.content)}" end)

    summary =
      "**Team Decision Reached**\n\nProposal:\n#{proposal_text}\n\nAgreed by: #{Enum.join(agreements, ", ")}"

    if disagreements != [] do
      summary <> "\n\nRemaining concerns:\n#{Enum.join(disagreements, "\n")}"
    else
      summary
    end
  end

  defp build_disagreement_summary(messages) do
    points =
      messages
      |> Enum.map(fn msg -> "- #{msg.sender}: #{extract_first_sentence(msg.content)}" end)
      |> Enum.join("\n")

    "**The team could not fully agree within the discussion rounds.**\n\nFinal positions:\n#{points}"
  end

  defp extract_proposal_sentence(content) do
    case Regex.run(
           ~r/((?:I propose we|My recommendation is|I suggest we)[^.!?\n]*[.!?]?)/i,
           content
         ) do
      [_, sentence] -> String.trim(sentence)
      nil -> extract_first_sentence(content)
    end
  end

  defp extract_first_sentence(content) do
    content
    |> String.split(~r/[.!?\n]/, parts: 2)
    |> hd()
    |> String.trim()
    |> String.slice(0, 200)
  end
end
