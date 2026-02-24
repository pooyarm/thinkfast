defmodule ThinkFast.Cost.Tracker do
  @moduledoc """
  Accumulates token usage and dollar cost for the current session.
  """

  use GenServer

  @pricing %{
    claude_sonnet: %{input: 3.0 / 1_000_000, output: 15.0 / 1_000_000},
    claude_haiku: %{input: 0.25 / 1_000_000, output: 1.25 / 1_000_000}
  }

  defstruct total_input_tokens: 0,
            total_output_tokens: 0,
            total_cost: 0.0,
            calls: []

  # --- Public API ---

  def start_link(opts \\ []) do
    GenServer.start_link(__MODULE__, %__MODULE__{}, opts)
  end

  @doc """
  Record token usage from an LLM call.
  Calculates cost from the pricing table and appends to the session log.
  """
  def record(pid, model, input_tokens, output_tokens, persona_name \\ nil) do
    GenServer.cast(pid, {:record, model, input_tokens, output_tokens, persona_name})
  end

  @doc "Returns cumulative cost and token counts for the session."
  def get_cost(pid) do
    GenServer.call(pid, :get_cost)
  end

  @doc "Resets all counters to zero."
  def reset(pid) do
    GenServer.cast(pid, :reset)
  end

  # --- Callbacks ---

  @impl true
  def init(state), do: {:ok, state}

  @impl true
  def handle_cast({:record, model, input_tokens, output_tokens, persona_name}, state) do
    rates = Map.fetch!(@pricing, model)
    cost = input_tokens * rates.input + output_tokens * rates.output

    entry = %{
      model: model,
      input_tokens: input_tokens,
      output_tokens: output_tokens,
      cost: cost,
      persona_name: persona_name,
      timestamp: DateTime.utc_now()
    }

    new_state = %{
      state
      | total_input_tokens: state.total_input_tokens + input_tokens,
        total_output_tokens: state.total_output_tokens + output_tokens,
        total_cost: state.total_cost + cost,
        calls: state.calls ++ [entry]
    }

    {:noreply, new_state}
  end

  @impl true
  def handle_cast(:reset, _state) do
    {:noreply, %__MODULE__{}}
  end

  @impl true
  def handle_call(:get_cost, _from, state) do
    result = %{
      total_cost: state.total_cost,
      total_input_tokens: state.total_input_tokens,
      total_output_tokens: state.total_output_tokens
    }

    {:reply, result, state}
  end
end
