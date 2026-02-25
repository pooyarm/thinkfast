defmodule ThinkfastWeb.ChatLive do
  use ThinkfastWeb, :live_view

  alias ThinkFast.Discussion.{Supervisor, Orchestrator}
  alias ThinkFast.Codebase.Analyzer
  alias ThinkFast.Persona.Attributes

  @pubsub Thinkfast.PubSub

  @persona_meta Attributes.all()
               |> Enum.map(fn a -> {a.name, %{color: a.color, role: a.role}} end)
               |> Map.new()

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     assign(socket,
       phase: :setup,
       repo_path: "",
       messages: [],
       typing: nil,
       cost: %{total_cost: 0.0, total_input_tokens: 0, total_output_tokens: 0},
       session_info: nil,
       analyzer_ready: false,
       error: nil
     ), layout: false}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div class="flex flex-col h-screen bg-base-300">
      <%= case @phase do %>
        <% :setup -> %>
          <.setup_screen repo_path={@repo_path} error={@error} />
        <% :loading -> %>
          <.loading_screen repo_path={@repo_path} />
        <% :chatting -> %>
          <.chat_screen
            messages={@messages}
            typing={@typing}
            cost={@cost}
            repo_path={@repo_path}
          />
      <% end %>
    </div>
    """
  end

  # --- Setup Screen ---

  defp setup_screen(assigns) do
    ~H"""
    <div class="flex-1 flex items-center justify-center">
      <div class="w-full max-w-lg px-6">
        <div class="text-center mb-10">
          <h1 class="text-4xl font-bold tracking-tight text-base-content">
            ThinkFast
          </h1>
          <p class="mt-3 text-base-content/60 text-lg">
            Dev Team Simulator
          </p>
        </div>

        <form phx-submit="start_session" class="card bg-base-200 shadow-xl">
          <div class="card-body gap-6">
            <div class="form-control">
              <label class="label">
                <span class="label-text text-base font-medium">Repository path</span>
              </label>
              <input
                type="text"
                name="repo_path"
                value={@repo_path}
                placeholder="/path/to/your/project"
                class="input input-bordered w-full bg-base-300 focus:input-primary"
                autofocus
                required
              />
            </div>

            <div :if={@error} class="alert alert-error text-sm">
              {@error}
            </div>

            <button type="submit" class="btn btn-primary w-full">
              Start Session
            </button>
          </div>
        </form>
      </div>
    </div>
    """
  end

  # --- Loading Screen ---

  defp loading_screen(assigns) do
    ~H"""
    <div class="flex-1 flex items-center justify-center">
      <div class="text-center">
        <span class="loading loading-spinner loading-lg text-primary"></span>
        <p class="mt-6 text-lg text-base-content/80">Analyzing repository...</p>
        <p class="mt-2 text-sm text-base-content/50 font-mono">{@repo_path}</p>
      </div>
    </div>
    """
  end

  # --- Chat Screen ---

  defp chat_screen(assigns) do
    ~H"""
    <header class="navbar bg-base-200 border-b border-base-300 px-6 min-h-14 shrink-0">
      <div class="flex-1">
        <span class="text-lg font-bold tracking-tight">ThinkFast</span>
      </div>
      <div class="flex-none hidden sm:block">
        <span class="text-xs font-mono text-base-content/50">{@repo_path}</span>
      </div>
      <div class="flex-none ml-6">
        <div class="badge badge-ghost font-mono text-xs gap-1">
          ${Float.round(@cost.total_cost, 4)}
          <span class="text-base-content/40">|</span>
          {format_tokens(@cost.total_input_tokens + @cost.total_output_tokens)} tokens
        </div>
      </div>
    </header>

    <div
      id="message-list"
      phx-hook="ScrollBottom"
      class="flex-1 overflow-y-auto px-4 py-6 space-y-1"
    >
      <div :for={msg <- @messages} id={"msg-#{msg.id}"}>
        <%= case msg.type do %>
          <% :agent -> %>
            <.agent_message msg={msg} />
          <% :human -> %>
            <.human_message msg={msg} />
          <% :system -> %>
            <.system_message msg={msg} />
        <% end %>
      </div>

      <.typing_indicator :if={@typing} name={@typing} meta={persona_meta(@typing)} />
    </div>

    <div class="shrink-0 border-t border-base-300 bg-base-200 px-4 py-3">
      <form phx-submit="send_message" class="flex gap-3">
        <input
          type="text"
          name="content"
          placeholder="Type a message to the team..."
          class="input input-bordered flex-1 bg-base-300 focus:input-primary"
          autocomplete="off"
          autofocus
          id="chat-input"
          phx-hook="ScrollBottom"
        />
        <button type="submit" class="btn btn-primary">
          Send
        </button>
      </form>
    </div>
    """
  end

  # --- Message Components ---

  defp agent_message(assigns) do
    ~H"""
    <div class="flex gap-3 py-3 pl-4 border-l-4" style={"border-color: #{@msg.color}"}>
      <div
        class="w-9 h-9 rounded-full flex items-center justify-center text-white text-sm font-bold shrink-0"
        style={"background-color: #{@msg.color}"}
      >
        {String.first(@msg.sender)}
      </div>
      <div class="min-w-0 flex-1">
        <div class="flex items-center gap-2 mb-1">
          <span class="font-semibold text-sm" style={"color: #{@msg.color}"}>
            {@msg.sender}
          </span>
          <span class="badge badge-sm badge-outline text-xs opacity-60">{@msg.role}</span>
          <span class="text-xs text-base-content/30 ml-auto">
            {format_time(@msg.timestamp)}
          </span>
        </div>
        <div class="text-sm text-base-content/85 whitespace-pre-wrap break-words leading-relaxed">
          {@msg.content}
        </div>
      </div>
    </div>
    """
  end

  defp human_message(assigns) do
    ~H"""
    <div class="flex gap-3 py-3 pl-4 border-l-4" style="border-color: #6366F1">
      <div class="w-9 h-9 rounded-full flex items-center justify-center text-white text-sm font-bold shrink-0 bg-indigo-500">
        Y
      </div>
      <div class="min-w-0 flex-1">
        <div class="flex items-center gap-2 mb-1">
          <span class="font-semibold text-sm text-indigo-400">You</span>
          <span class="text-xs text-base-content/30 ml-auto">
            {format_time(@msg.timestamp)}
          </span>
        </div>
        <div class="text-sm text-base-content/85 whitespace-pre-wrap break-words leading-relaxed">
          {@msg.content}
        </div>
      </div>
    </div>
    """
  end

  defp system_message(assigns) do
    ~H"""
    <div class="py-2 text-center">
      <span class="text-xs text-base-content/40 italic">
        {@msg.content}
      </span>
    </div>
    """
  end

  defp typing_indicator(assigns) do
    ~H"""
    <div class="flex items-center gap-2 py-2 pl-4">
      <div
        class="w-2 h-2 rounded-full animate-pulse"
        style={"background-color: #{@meta.color}"}
      >
      </div>
      <span class="text-sm text-base-content/50 italic">
        {@name} is typing...
      </span>
    </div>
    """
  end

  # --- Events ---

  @impl true
  def handle_event("start_session", %{"repo_path" => path}, socket) do
    path = String.trim(path)

    if path == "" do
      {:noreply, assign(socket, error: "Please enter a repository path.")}
    else
      case Supervisor.start_session(path) do
        {:ok, session} ->
          Phoenix.PubSub.subscribe(@pubsub, "discussion:#{session.session_id}")
          Process.send_after(self(), :check_analyzer, 1_000)

          {:noreply,
           assign(socket,
             phase: :loading,
             repo_path: path,
             session_info: session,
             error: nil
           )}

        {:error, reason} ->
          {:noreply, assign(socket, error: "Failed to start session: #{inspect(reason)}")}
      end
    end
  end

  @impl true
  def handle_event("send_message", %{"content" => content}, socket) do
    content = String.trim(content)

    if content != "" && socket.assigns.session_info do
      Orchestrator.human_message(socket.assigns.session_info.orchestrator, content)
    end

    {:noreply, socket}
  end

  # --- Orchestrator Notifications ---

  @impl true
  def handle_info({:orchestrator, {:typing, name}}, socket) do
    {:noreply, assign(socket, typing: name)}
  end

  @impl true
  def handle_info({:orchestrator, {:new_message, msg}}, socket) do
    display_msg = build_display_message(msg)
    messages = socket.assigns.messages ++ [display_msg]
    {:noreply, assign(socket, messages: messages, typing: nil)}
  end

  @impl true
  def handle_info({:orchestrator, {:cost_updated, cost}}, socket) do
    {:noreply, assign(socket, cost: cost)}
  end

  @impl true
  def handle_info({:orchestrator, {:round_complete, n}}, socket) do
    separator = %{
      id: System.unique_integer([:positive]),
      sender: "System",
      role: nil,
      color: nil,
      content: "--- Round #{n} complete ---",
      timestamp: DateTime.utc_now(),
      type: :system
    }

    {:noreply, assign(socket, messages: socket.assigns.messages ++ [separator])}
  end

  @impl true
  def handle_info({:orchestrator, {:discussion_complete, result}}, socket) do
    summary =
      case result do
        {:converged, text} -> text
        {:max_rounds, text} -> text
        {:error, reason} -> "Discussion ended with error: #{inspect(reason)}"
      end

    msg = %{
      id: System.unique_integer([:positive]),
      sender: "System",
      role: nil,
      color: nil,
      content: summary,
      timestamp: DateTime.utc_now(),
      type: :system
    }

    {:noreply, assign(socket, messages: socket.assigns.messages ++ [msg], typing: nil)}
  end

  @impl true
  def handle_info(:check_analyzer, socket) do
    case socket.assigns.session_info do
      nil ->
        {:noreply, socket}

      session ->
        case Analyzer.get_overview(session.analyzer) do
          {:ok, _overview} ->
            {:noreply, assign(socket, phase: :chatting, analyzer_ready: true)}

          {:loading, _partial} ->
            Process.send_after(self(), :check_analyzer, 2_000)
            {:noreply, socket}
        end
    end
  end

  @impl true
  def handle_info(_msg, socket), do: {:noreply, socket}

  # --- Helpers ---

  defp build_display_message(msg) do
    meta = persona_meta(msg.sender)

    %{
      id: System.unique_integer([:positive]),
      sender: msg.sender,
      role: (meta && meta.role) || nil,
      color: (meta && meta.color) || nil,
      content: msg.content,
      timestamp: msg.timestamp,
      type: msg.type
    }
  end

  defp persona_meta(name), do: Map.get(@persona_meta, name)

  defp format_time(%DateTime{} = dt) do
    Calendar.strftime(dt, "%H:%M")
  end

  defp format_time(_), do: ""

  defp format_tokens(n) when n >= 1_000, do: "#{Float.round(n / 1_000, 1)}k"
  defp format_tokens(n), do: "#{n}"
end
