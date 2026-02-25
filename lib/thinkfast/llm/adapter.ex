defmodule ThinkFast.LLM.Adapter do
  @moduledoc """
  Behaviour for LLM provider adapters.

  Each adapter (Anthropic, OpenAI, etc.) implements this behaviour to normalize
  the provider-specific request/response formats behind a common interface.

  Models are referenced by abstract tiers:
    - `:primary` — high-capability model (e.g. Claude Sonnet, GPT-4o)
    - `:fast` — low-cost quick model (e.g. Claude Haiku, GPT-4o-mini)
  """

  @type model :: :primary | :fast
  @type message :: %{role: String.t(), content: String.t() | [map()]}
  @type usage :: %{input_tokens: non_neg_integer(), output_tokens: non_neg_integer()}

  @type tool_use_result :: %{
          tool_use: [%{id: String.t(), name: String.t(), input: map()}],
          text: String.t() | nil,
          raw_content: term(),
          usage: usage()
        }

  @type text_result :: %{content: String.t(), usage: usage()}

  @type chat_result :: {:ok, tool_use_result() | text_result()} | {:error, term()}

  @doc """
  Send a chat request to the LLM provider.

  ## Parameters
    - `model` - `:primary` or `:fast`
    - `system_prompt` - The system message defining agent behavior
    - `messages` - List of message maps with `:role` and `:content` keys
    - `opts` - Optional keyword list:
      - `:max_tokens` - Max tokens in response (default: adapter-specific)
      - `:tools` - List of tool definition maps (provider-neutral format)
  """
  @callback chat(model(), String.t(), [message()], keyword()) :: chat_result()

  @doc """
  Build the messages to append to the conversation after a tool-calling round.

  Takes the raw assistant content (from the `raw_content` field of the tool_use response)
  and a list of `%{id: tool_call_id, name: tool_name, result: result_string}` maps.

  Returns a list of messages to append, in the provider's expected format.
  """
  @callback format_tool_round_messages(raw_content :: term(), [
              %{id: String.t(), name: String.t(), result: String.t()}
            ]) :: [map()]

  @doc """
  Transform provider-neutral tool definitions into the provider's expected format.

  The neutral format uses `input_schema` as the key for the JSON Schema object.
  Each adapter translates to its own format (e.g. Anthropic keeps `input_schema`,
  OpenAI wraps in `function` with `parameters`).
  """
  @callback transform_tools([map()]) :: [map()]

  @doc """
  Returns the pricing map for this adapter's models.

  Returns `%{primary: %{input: cost_per_token, output: cost_per_token}, fast: %{...}}`.
  """
  @callback pricing() :: %{
              primary: %{input: float(), output: float()},
              fast: %{input: float(), output: float()}
            }
end
