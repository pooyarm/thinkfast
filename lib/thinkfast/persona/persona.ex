defmodule ThinkFast.Persona do
  @moduledoc """
  GenServer representing a single team persona.
  Produces LLM responses that stay in character, with optional tool-calling
  against the CodebaseAnalyzer.
  """

  use GenServer

  require Logger

  alias ThinkFast.Persona.{Attributes, PromptBuilder}
  alias ThinkFast.LLM.{Client, Tools}

  @respond_timeout 180_000
  @max_tool_iterations 3

  defstruct [:attrs]

  @type t :: %__MODULE__{attrs: Attributes.t()}

  # --- Public API ---

  def start_link(%Attributes{} = attrs, opts \\ []) do
    GenServer.start_link(__MODULE__, attrs, opts)
  end

  @doc """
  Ask this persona to respond to the current discussion.
  Returns `{:ok, %{content: string, usage: map}}` or `{:error, reason}`.

  ## Options
    - `:analyzer_pid` — PID of the Analyzer GenServer for tool execution
    - `:notify_fn` — Optional callback `fn(event) -> :ok` for debug events
    - `:round_number` — Current discussion round (default: 1)
  """
  def respond(pid, conversation_history, codebase_context, current_topic, opts \\ []) do
    GenServer.call(
      pid,
      {:respond, conversation_history, codebase_context, current_topic, opts},
      @respond_timeout
    )
  end

  @doc "Returns the full persona state for inspection by the Orchestrator."
  def get_state(pid) do
    GenServer.call(pid, :get_state, 15_000)
  end

  # --- GenServer Callbacks ---

  @impl true
  def init(%Attributes{} = attrs) do
    {:ok, %__MODULE__{attrs: attrs}}
  end

  @impl true
  def handle_call(
        {:respond, conversation_history, codebase_context, current_topic, opts},
        _from,
        state
      ) do
    result =
      try do
        system_prompt = build_full_system_prompt(state.attrs)

        round_number = Keyword.get(opts, :round_number, 1)

        user_message =
          PromptBuilder.build_user_message(
            codebase_context,
            conversation_history,
            current_topic,
            round_number
          )

        messages = [%{role: "user", content: user_message}]
        analyzer_pid = Keyword.get(opts, :analyzer_pid)
        notify_fn = Keyword.get(opts, :notify_fn)

        if analyzer_pid do
          tools = Tools.definitions()

          tool_loop(
            state.attrs.model,
            system_prompt,
            messages,
            tools,
            analyzer_pid,
            notify_fn,
            state.attrs.name,
            0,
            %{input_tokens: 0, output_tokens: 0}
          )
        else
          Client.chat(state.attrs.model, system_prompt, messages)
        end
      catch
        kind, reason ->
          Logger.error(
            "Persona #{state.attrs.name} crashed during respond: " <>
              Exception.format(kind, reason, __STACKTRACE__)
          )

          {:error, {:persona_crash, inspect(reason)}}
      end

    {:reply, result, state}
  end

  @impl true
  def handle_call(:get_state, _from, state) do
    {:reply, state, state}
  end

  # --- Tool-calling loop ---

  defp tool_loop(
         model,
         system_prompt,
         messages,
         tools,
         analyzer_pid,
         notify_fn,
         persona_name,
         iteration,
         total_usage
       ) do
    case Client.chat(model, system_prompt, messages, tools: tools) do
      {:ok, %{tool_use: tool_blocks, raw_content: raw_content, usage: usage}}
      when iteration < @max_tool_iterations ->
        total_usage = merge_usage(total_usage, usage)
        tool_results = execute_tools(tool_blocks, analyzer_pid, notify_fn, persona_name)
        round_messages = Client.adapter().format_tool_round_messages(raw_content, tool_results)

        next_messages = messages ++ round_messages

        tool_loop(
          model,
          system_prompt,
          next_messages,
          tools,
          analyzer_pid,
          notify_fn,
          persona_name,
          iteration + 1,
          total_usage
        )

      {:ok, %{tool_use: _, usage: usage}} ->
        total_usage = merge_usage(total_usage, usage)
        Logger.info("#{persona_name} hit max tool iterations, forcing text response")

        case Client.chat(model, system_prompt, messages) do
          {:ok, %{content: text, usage: u}} ->
            {:ok, %{content: text, usage: merge_usage(total_usage, u)}}

          error ->
            error
        end

      {:ok, %{content: text, usage: usage}} ->
        {:ok, %{content: text, usage: merge_usage(total_usage, usage)}}

      {:error, _} = error ->
        error
    end
  end

  defp execute_tools(tool_blocks, analyzer_pid, notify_fn, persona_name) do
    Enum.map(tool_blocks, fn %{id: id, name: name, input: input} ->
      maybe_notify(notify_fn, {:tool_call, persona_name, name, input})

      result = Tools.execute(name, input, analyzer_pid)

      result_preview = truncate_preview(result, 200)
      maybe_notify(notify_fn, {:tool_result, persona_name, name, result_preview})

      %{id: id, name: name, result: result}
    end)
  end

  defp maybe_notify(nil, _event), do: :ok
  defp maybe_notify(notify_fn, event) when is_function(notify_fn, 1), do: notify_fn.(event)

  defp truncate_preview(text, max) when byte_size(text) <= max, do: text
  defp truncate_preview(text, max), do: String.slice(text, 0, max) <> "..."

  defp merge_usage(a, b) do
    %{
      input_tokens: a.input_tokens + b.input_tokens,
      output_tokens: a.output_tokens + b.output_tokens
    }
  end

  # --- System prompt ---

  defp build_full_system_prompt(attrs) do
    base_prompt = PromptBuilder.build_system_prompt(attrs)
    tool_section = Tools.tool_instructions(attrs.ai_proficiency)
    base_prompt <> "\n\n" <> tool_section
  end
end
