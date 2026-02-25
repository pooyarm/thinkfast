defmodule ThinkFast.Discussion.Convergence do
  @moduledoc """
  Uses an LLM call to evaluate whether a discussion round has converged
  on an answer to the original question.
  """

  require Logger

  alias ThinkFast.Cost.Tracker, as: CostTracker
  alias ThinkFast.LLM.Client

  @type message :: %{sender: String.t(), content: String.t()}
  @type result :: :continue | {:converged, String.t()} | {:max_rounds, String.t()}

  @doc """
  Checks whether the latest round's messages indicate convergence.
  Makes a Haiku LLM call to evaluate the discussion against the original question.

  Returns:
  - `:continue` — discussion should keep going
  - `{:converged, summary}` — team reached agreement
  - `{:max_rounds, summary}` — max rounds hit
  """
  @spec check([message()], non_neg_integer(), non_neg_integer(), String.t(), pid()) :: result()
  def check(round_messages, round_number, max_rounds, topic, cost_tracker_pid) do
    case evaluate_with_llm(round_messages, topic, cost_tracker_pid) do
      {:ok, %{"answered" => true, "answer" => answer, "disagreement" => false}} ->
        {:converged, "**Team Decision Reached**\n\n#{answer}"}

      {:ok, %{"answered" => true, "answer" => answer, "disagreement" => true}}
      when round_number >= max_rounds ->
        {:max_rounds,
         "**Max rounds reached.**\n\nBest answer so far: #{answer}\n\n(Some team members still had concerns.)"}

      {:ok, %{"answered" => false}} when round_number >= max_rounds ->
        {:max_rounds, build_max_rounds_summary(round_messages)}

      {:ok, _} ->
        :continue

      {:error, reason} ->
        Logger.warning(
          "Convergence LLM check failed: #{inspect(reason)}, defaulting to :continue"
        )

        if round_number >= max_rounds do
          {:max_rounds, build_max_rounds_summary(round_messages)}
        else
          :continue
        end
    end
  end

  defp evaluate_with_llm(round_messages, topic, cost_tracker_pid) do
    formatted =
      round_messages
      |> Enum.map(fn msg -> "#{msg.sender}: #{msg.content}" end)
      |> Enum.join("\n\n")

    system = "You evaluate team discussions. Respond with JSON only, no other text."

    user_msg = """
    The team was asked this question:
    "#{topic}"

    Here are the messages from the latest round:
    #{formatted}

    Answer in valid JSON only:
    {"answered": true or false, "answer": "one sentence summary of the answer if answered, otherwise empty string", "disagreement": true or false}
    """

    case Client.chat(:fast, system, [%{role: "user", content: user_msg}], max_tokens: 256) do
      {:ok, %{content: content, usage: usage}} ->
        CostTracker.record(
          cost_tracker_pid,
          :fast,
          usage.input_tokens,
          usage.output_tokens,
          "System:convergence"
        )

        parse_json_response(content)

      {:error, _} = error ->
        error
    end
  end

  defp parse_json_response(content) do
    cleaned =
      content
      |> String.trim()
      |> String.replace(~r/^```json\s*/, "")
      |> String.replace(~r/\s*```$/, "")
      |> String.trim()

    case Jason.decode(cleaned) do
      {:ok, %{"answered" => _, "answer" => _, "disagreement" => _} = result} ->
        {:ok, result}

      {:ok, other} ->
        Logger.warning("Convergence LLM returned unexpected JSON shape: #{inspect(other)}")
        {:error, :unexpected_json}

      {:error, _} ->
        Logger.warning("Convergence LLM returned non-JSON: #{inspect(content)}")
        {:error, :invalid_json}
    end
  end

  defp build_max_rounds_summary(round_messages) do
    points =
      round_messages
      |> Enum.map(fn msg ->
        first_sentence =
          msg.content
          |> String.split(~r/[.!?\n]/, parts: 2)
          |> hd()
          |> String.trim()
          |> String.slice(0, 200)

        "- #{msg.sender}: #{first_sentence}"
      end)
      |> Enum.join("\n")

    "**The team could not fully agree within the discussion rounds.**\n\nFinal positions:\n#{points}"
  end
end
