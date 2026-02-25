defmodule ThinkFast.LLM.Client do
  @moduledoc """
  Thin dispatcher for LLM calls.

  Delegates to the configured adapter (Anthropic, OpenAI, etc.) based on
  the `:llm_adapter` application config. Defaults to the Anthropic adapter.

  ## Configuration

      config :thinkfast, :llm_adapter, ThinkFast.LLM.Adapters.Anthropic

  Models use abstract tiers:
    - `:primary` — high-capability model
    - `:fast` — low-cost quick model
  """

  @type model :: :primary | :fast
  @type message :: %{role: String.t(), content: String.t()}
  @type usage :: %{input_tokens: non_neg_integer(), output_tokens: non_neg_integer()}
  @type text_result :: %{content: String.t(), usage: usage()}
  @type tool_use_result :: %{
          tool_use: [%{id: String.t(), name: String.t(), input: map()}],
          text: String.t() | nil,
          raw_content: term(),
          usage: usage()
        }
  @type chat_result :: {:ok, text_result() | tool_use_result()} | {:error, term()}

  @doc """
  Send a chat request to the configured LLM adapter.

  ## Parameters
    - `model` - `:primary` or `:fast`
    - `system_prompt` - The system message defining agent behavior
    - `messages` - List of `%{role: "user" | "assistant", content: "..."}` maps
    - `opts` - Optional keyword list:
      - `:max_tokens` - Max tokens in response
      - `:tools` - List of tool definition maps
  """
  @spec chat(model(), String.t(), [message()], keyword()) :: chat_result()
  def chat(model, system_prompt, messages, opts \\ []) do
    adapter().chat(model, system_prompt, messages, opts)
  end

  @doc "Returns the currently configured adapter module."
  @spec adapter() :: module()
  def adapter do
    Application.get_env(:thinkfast, :llm_adapter, ThinkFast.LLM.Adapters.Anthropic)
  end
end
