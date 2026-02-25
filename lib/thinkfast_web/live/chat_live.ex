defmodule ThinkfastWeb.ChatLive do
  use ThinkfastWeb, :live_view

  alias ThinkFast.Discussion.{Supervisor, Orchestrator}
  alias ThinkFast.Codebase.{Analyzer, GitCloner}
  alias ThinkFast.Persona.Attributes

  import ThinkfastWeb.Components.Markdown

  @pubsub Thinkfast.PubSub

  @persona_meta Attributes.all()
                |> Enum.map(fn a -> {a.name, %{color: a.color, role: a.role}} end)
                |> Map.new()

  @impl true
  def mount(params, _session, socket) do
    {:ok,
     assign(socket,
       phase: :setup,
       repo_path: "",
       display_path: "",
       temp_dir: nil,
       messages: [],
       typing: nil,
       cost: %{total_cost: 0.0, total_input_tokens: 0, total_output_tokens: 0},
       session_info: nil,
       analyzer_ready: false,
       error: nil,
       form_id: 0,
       debug: params["debug"] != nil
     ), layout: false}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div class="flex flex-col h-screen bg-base-300">
      <%= case @phase do %>
        <% :setup -> %>
          <.setup_screen repo_path={@repo_path} error={@error} />
        <% :cloning -> %>
          <.cloning_screen display_path={@display_path} />
        <% :loading -> %>
          <.loading_screen display_path={@display_path} />
        <% :chatting -> %>
          <.chat_screen
            messages={@messages}
            typing={@typing}
            cost={@cost}
            display_path={@display_path}
            form_id={@form_id}
            debug={@debug}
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
                <span class="label-text text-base font-medium">Repository path or URL</span>
              </label>
              <input
                type="text"
                name="repo_path"
                value={@repo_path}
                placeholder="/path/to/project or https://github.com/user/repo"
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

  defp cloning_screen(assigns) do
    ~H"""
    <div class="flex-1 flex items-center justify-center">
      <div class="text-center">
        <span class="loading loading-spinner loading-lg text-primary"></span>
        <p class="mt-6 text-lg text-base-content/80">Cloning repository...</p>
        <p class="mt-2 text-sm text-base-content/50 font-mono">{@display_path}</p>
      </div>
    </div>
    """
  end

  defp loading_screen(assigns) do
    ~H"""
    <div class="flex-1 flex items-center justify-center">
      <div class="text-center">
        <span class="loading loading-spinner loading-lg text-primary"></span>
        <p class="mt-6 text-lg text-base-content/80">Analyzing repository...</p>
        <p class="mt-2 text-sm text-base-content/50 font-mono">{@display_path}</p>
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
        <span class="text-xs font-mono text-base-content/50">{@display_path}</span>
      </div>
      <div :if={@debug} class="flex-none ml-4">
        <div class="badge badge-warning badge-sm font-mono text-xs">DEBUG</div>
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
      <form id={"chat-form-#{@form_id}"} phx-submit="send_message" class="flex gap-3">
        <input
          type="text"
          name="content"
          placeholder="Type a message to the team..."
          class="input input-bordered flex-1 bg-base-300 focus:input-primary"
          autocomplete="off"
          autofocus
          id={"chat-input-#{@form_id}"}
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
        <div class="text-sm text-base-content/85 break-words leading-relaxed">
          <.markdown content={@msg.content} />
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
        <div class="text-sm text-base-content/85 break-words leading-relaxed">
          <.markdown content={@msg.content} />
        </div>
      </div>
    </div>
    """
  end

  defp system_message(%{msg: %{subtype: :round_separator}} = assigns) do
    ~H"""
    <div class="divider text-base-content/30 text-xs my-4">{@msg.content}</div>
    """
  end

  defp system_message(%{msg: %{subtype: :summary}} = assigns) do
    ~H"""
    <div class="mx-auto max-w-2xl my-4 p-4 rounded-lg bg-base-200 border border-primary/30">
      <div class="text-xs font-semibold text-primary mb-2">Discussion Complete</div>
      <div class="text-sm text-base-content/80 break-words">
        <.markdown content={@msg.content} />
      </div>
    </div>
    """
  end

  defp system_message(%{msg: %{subtype: :debug}} = assigns) do
    ~H"""
    <div class="flex items-center gap-2 py-1 px-4 ml-12">
      <span class="text-xs text-base-content/30 font-mono">&gt;</span>
      <span class="text-xs text-base-content/40 font-mono">{@msg.content}</span>
    </div>
    """
  end

  defp system_message(%{msg: %{subtype: :error}} = assigns) do
    ~H"""
    <div class="flex items-center gap-2 py-2 px-4 my-1">
      <span class="text-warning text-xs">&#9888;</span>
      <span class="text-xs text-warning/80 italic">{@msg.content}</span>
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

    case validate_repo_path(path) do
      {:ok, :git_url} ->
        lv = self()
        Task.start(fn -> send(lv, {:clone_done, GitCloner.clone(path)}) end)

        {:noreply,
         assign(socket,
           phase: :cloning,
           repo_path: path,
           display_path: GitCloner.display_name(path),
           error: nil
         )}

      :ok ->
        start_local_session(path, socket)

      {:error, message} ->
        {:noreply, assign(socket, repo_path: path, error: message)}
    end
  end

  @impl true
  def handle_event("send_message", %{"content" => content}, socket) do
    content = String.trim(content)

    if content != "" && socket.assigns.session_info do
      Orchestrator.human_message(socket.assigns.session_info.orchestrator, content)
    end

    {:noreply, assign(socket, form_id: socket.assigns.form_id + 1)}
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
      content: "Round #{n}",
      timestamp: DateTime.utc_now(),
      type: :system,
      subtype: :round_separator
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
      type: :system,
      subtype: :summary
    }

    {:noreply, assign(socket, messages: socket.assigns.messages ++ [msg], typing: nil)}
  end

  @impl true
  def handle_info({:orchestrator, {:debug, event}}, socket) do
    if socket.assigns.debug do
      debug_msg = build_debug_message(event)
      {:noreply, assign(socket, messages: socket.assigns.messages ++ [debug_msg])}
    else
      {:noreply, socket}
    end
  end

  @impl true
  def handle_info({:clone_done, {:ok, temp_dir}}, socket) do
    socket = assign(socket, temp_dir: temp_dir)
    start_local_session(temp_dir, socket)
  end

  @impl true
  def handle_info({:clone_done, {:error, reason}}, socket) do
    {:noreply, assign(socket, phase: :setup, error: reason)}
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

  @impl true
  def terminate(_reason, socket) do
    if session = socket.assigns[:session_info] do
      Supervisor.stop_session(session.session_id)
    end

    GitCloner.cleanup(socket.assigns[:temp_dir])
  end

  # --- Helpers ---

  defp start_local_session(path, socket) do
    case Supervisor.start_session(path, debug?: socket.assigns.debug) do
      {:ok, session} ->
        Phoenix.PubSub.subscribe(@pubsub, "discussion:#{session.session_id}")
        Process.send_after(self(), :check_analyzer, 1_000)

        display =
          if socket.assigns.display_path != "", do: socket.assigns.display_path, else: path

        {:noreply,
         assign(socket,
           phase: :loading,
           repo_path: path,
           display_path: display,
           session_info: session,
           error: nil
         )}

      {:error, reason} ->
        {:noreply, assign(socket, error: "Failed to start session: #{inspect(reason)}")}
    end
  end

  defp validate_repo_path(""), do: {:error, "Please enter a repository path or URL."}

  defp validate_repo_path(path) do
    if GitCloner.git_url?(path) do
      {:ok, :git_url}
    else
      validate_local_path(path)
    end
  end

  defp validate_local_path(path) do
    cond do
      File.regular?(path) ->
        {:error, "\"#{path}\" is a file, not a directory. Please provide a directory path."}

      not File.dir?(path) ->
        {:error, "Directory not found: #{path}"}

      true ->
        case File.ls(path) do
          {:ok, []} -> {:error, "Repository appears to be empty."}
          {:ok, _} -> :ok
          {:error, reason} -> {:error, "Cannot read directory: #{inspect(reason)}"}
        end
    end
  end

  defp build_display_message(msg) do
    meta = persona_meta(msg.sender)

    subtype =
      if msg.type == :system && String.contains?(msg.content, "couldn't respond") do
        :error
      else
        :info
      end

    %{
      id: System.unique_integer([:positive]),
      sender: msg.sender,
      role: (meta && meta.role) || nil,
      color: (meta && meta.color) || nil,
      content: msg.content,
      timestamp: msg.timestamp,
      type: msg.type,
      subtype: subtype
    }
  end

  defp persona_meta(name), do: Map.get(@persona_meta, name)

  defp format_time(%DateTime{} = dt) do
    Calendar.strftime(dt, "%H:%M")
  end

  defp format_time(_), do: ""

  defp format_tokens(n) when n >= 1_000, do: "#{Float.round(n / 1_000, 1)}k"
  defp format_tokens(n), do: "#{n}"

  defp build_debug_message({:tool_call, persona, "search_files", %{"query" => query}}) do
    %{
      id: System.unique_integer([:positive]),
      sender: "System",
      role: nil,
      color: nil,
      content: "#{persona} searching for \"#{query}\"...",
      timestamp: DateTime.utc_now(),
      type: :system,
      subtype: :debug
    }
  end

  defp build_debug_message({:tool_call, persona, "read_file", %{"path" => path}}) do
    %{
      id: System.unique_integer([:positive]),
      sender: "System",
      role: nil,
      color: nil,
      content: "#{persona} reading #{path}",
      timestamp: DateTime.utc_now(),
      type: :system,
      subtype: :debug
    }
  end

  defp build_debug_message({:tool_call, persona, "get_file_summary", %{"path" => path}}) do
    %{
      id: System.unique_integer([:positive]),
      sender: "System",
      role: nil,
      color: nil,
      content: "#{persona} analyzing #{path}",
      timestamp: DateTime.utc_now(),
      type: :system,
      subtype: :debug
    }
  end

  defp build_debug_message({:tool_result, persona, "search_files", result}) do
    count =
      case Jason.decode(result) do
        {:ok, %{"count" => c}} -> c
        _ -> "?"
      end

    %{
      id: System.unique_integer([:positive]),
      sender: "System",
      role: nil,
      color: nil,
      content: "#{persona} found #{count} files",
      timestamp: DateTime.utc_now(),
      type: :system,
      subtype: :debug
    }
  end

  defp build_debug_message({:tool_result, persona, tool_name, _result}) do
    %{
      id: System.unique_integer([:positive]),
      sender: "System",
      role: nil,
      color: nil,
      content: "#{persona} got #{tool_name} result",
      timestamp: DateTime.utc_now(),
      type: :system,
      subtype: :debug
    }
  end

  defp build_debug_message({:tool_call, persona, tool_name, _input}) do
    %{
      id: System.unique_integer([:positive]),
      sender: "System",
      role: nil,
      color: nil,
      content: "#{persona} calling #{tool_name}",
      timestamp: DateTime.utc_now(),
      type: :system,
      subtype: :debug
    }
  end
end
