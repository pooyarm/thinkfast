defmodule ThinkfastWeb.Components.Markdown do
  @moduledoc """
  A component for rendering markdown content with proper styling.

  Supports:
  - Text styles: bold, italic, strikethrough
  - Typography: headings (h1-h6), paragraphs
  - Lists: ordered and unordered
  - Blocks: code blocks, blockquotes, inline code
  - Links

  ## Example

      <.markdown content="# Hello World" />
      <.markdown content="**Bold** and *italic* text" class="my-4" />
  """

  use Phoenix.Component

  attr :content, :string, default: nil
  attr :class, :string, default: nil
  attr :allow_line_break, :boolean, default: false

  @doc """
  Renders markdown content as HTML with proper styling.
  """
  def markdown(%{content: nil} = assigns) do
    ~H"""
    """
  end

  def markdown(%{content: ""} = assigns) do
    ~H"""
    """
  end

  def markdown(%{content: content, allow_line_break: true} = assigns) do
    {_status, ast, _messages} = EarmarkParser.as_ast(content, breaks: true)

    assigns = assign(assigns, :ast, ast)

    ~H"""
    <div class={@class}>
      <.render_node :for={node <- @ast} ast={node} />
    </div>
    """
  end

  def markdown(%{content: content} = assigns) do
    {_status, ast, _messages} = EarmarkParser.as_ast(content)

    assigns = assign(assigns, :ast, ast)

    ~H"""
    <div class={@class}>
      <.render_node :for={node <- @ast} ast={node} />
    </div>
    """
  end

  # Text node (plain string)
  defp render_node(%{ast: text} = assigns) when is_binary(text) do
    ~H"""
    {@ast}
    """
  end

  # Headings
  defp render_node(%{ast: {"h1", _attrs, children, _meta}} = assigns) do
    assigns = assign(assigns, :children, children)

    ~H"""
    <h1 class="typo-heading-2xlarge text-content-heading mb-4 mt-6 first:mt-0">
      <.render_node :for={child <- @children} ast={child} />
    </h1>
    """
  end

  defp render_node(%{ast: {"h2", _attrs, children, _meta}} = assigns) do
    assigns = assign(assigns, :children, children)

    ~H"""
    <h2 class="typo-heading-xlarge text-content-heading mb-3 mt-5 first:mt-0">
      <.render_node :for={child <- @children} ast={child} />
    </h2>
    """
  end

  defp render_node(%{ast: {"h3", _attrs, children, _meta}} = assigns) do
    assigns = assign(assigns, :children, children)

    ~H"""
    <h3 class="typo-heading-large text-content-heading mb-3 mt-4 first:mt-0">
      <.render_node :for={child <- @children} ast={child} />
    </h3>
    """
  end

  defp render_node(%{ast: {"h4", _attrs, children, _meta}} = assigns) do
    assigns = assign(assigns, :children, children)

    ~H"""
    <h4 class="typo-heading-medium text-content-heading mb-2 mt-4 first:mt-0">
      <.render_node :for={child <- @children} ast={child} />
    </h4>
    """
  end

  defp render_node(%{ast: {"h5", _attrs, children, _meta}} = assigns) do
    assigns = assign(assigns, :children, children)

    ~H"""
    <h5 class="typo-heading-medium text-content-heading mb-2 mt-3 first:mt-0">
      <.render_node :for={child <- @children} ast={child} />
    </h5>
    """
  end

  defp render_node(%{ast: {"h6", _attrs, children, _meta}} = assigns) do
    assigns = assign(assigns, :children, children)

    ~H"""
    <h6 class="typo-heading-medium text-content-heading mb-2 mt-3 first:mt-0">
      <.render_node :for={child <- @children} ast={child} />
    </h6>
    """
  end

  # Paragraph
  defp render_node(%{ast: {"p", _attrs, children, _meta}} = assigns) do
    assigns = assign(assigns, :children, children)

    ~H"""
    <p class="typo-medium-regular text-content-default mb-3 last:mb-0">
      <.render_node :for={child <- @children} ast={child} />
    </p>
    """
  end

  # Bold
  defp render_node(%{ast: {"strong", _attrs, children, _meta}} = assigns) do
    assigns = assign(assigns, :children, children)

    ~H"""
    <strong class="font-semibold text-content-heading">
      <.render_node :for={child <- @children} ast={child} />
    </strong>
    """
  end

  # Italic
  defp render_node(%{ast: {"em", _attrs, children, _meta}} = assigns) do
    assigns = assign(assigns, :children, children)

    ~H"""
    <em class="italic">
      <.render_node :for={child <- @children} ast={child} />
    </em>
    """
  end

  # Strikethrough
  defp render_node(%{ast: {"del", _attrs, children, _meta}} = assigns) do
    assigns = assign(assigns, :children, children)

    ~H"""
    <del class="line-through text-content-subtle">
      <.render_node :for={child <- @children} ast={child} />
    </del>
    """
  end

  # Link
  defp render_node(%{ast: {"a", attrs, children, _meta}} = assigns) do
    href = get_attr(attrs, "href", "#")
    assigns = assign(assigns, children: children, href: href)

    ~H"""
    <a
      href={@href}
      class="text-content-link font-medium hover:underline"
      target="_blank"
      rel="noopener noreferrer"
    >
      <.render_node :for={child <- @children} ast={child} />
    </a>
    """
  end

  # Unordered list
  defp render_node(%{ast: {"ul", _attrs, children, _meta}} = assigns) do
    assigns = assign(assigns, :children, children)

    ~H"""
    <ul class="list-disc list-inside typo-medium-regular text-content-default mb-3 ml-4 space-y-1">
      <.render_node :for={child <- @children} ast={child} />
    </ul>
    """
  end

  # Ordered list
  defp render_node(%{ast: {"ol", _attrs, children, _meta}} = assigns) do
    assigns = assign(assigns, :children, children)

    ~H"""
    <ol class="list-decimal list-inside typo-medium-regular text-content-default mb-3 ml-4 space-y-1">
      <.render_node :for={child <- @children} ast={child} />
    </ol>
    """
  end

  # List item
  defp render_node(%{ast: {"li", _attrs, children, _meta}} = assigns) do
    assigns = assign(assigns, :children, children)

    ~H"""
    <li>
      <.render_node :for={child <- @children} ast={child} />
    </li>
    """
  end

  # Code block (pre > code)
  defp render_node(%{ast: {"pre", _attrs, [{"code", code_attrs, children, _}], _meta}} = assigns) do
    language = get_attr(code_attrs, "class", "") |> extract_language()
    assigns = assign(assigns, children: children, language: language)

    ~H"""
    <pre class="bg-surface-neutral-subtle-default border border-frame-default rounded-lg p-4 mb-3 overflow-x-auto">
      <code class={["typo-small-regular font-mono text-content-default", @language && "language-#{@language}"]}>
        <.render_node :for={child <- @children} ast={child} />
      </code>
    </pre>
    """
  end

  # Standalone pre without code (fallback)
  defp render_node(%{ast: {"pre", _attrs, children, _meta}} = assigns) do
    assigns = assign(assigns, :children, children)

    ~H"""
    <pre class="bg-surface-neutral-subtle-default border border-frame-default rounded-lg p-4 mb-3 overflow-x-auto typo-small-regular font-mono text-content-default">
      <.render_node :for={child <- @children} ast={child} />
    </pre>
    """
  end

  # Inline code
  defp render_node(%{ast: {"code", _attrs, children, _meta}} = assigns) do
    assigns = assign(assigns, :children, children)

    ~H"""
    <code class="bg-surface-neutral-subtle-default text-content-heading typo-small-regular font-mono px-1.5 py-0.5 rounded border border-frame-default">
      <.render_node :for={child <- @children} ast={child} />
    </code>
    """
  end

  # Blockquote
  defp render_node(%{ast: {"blockquote", _attrs, children, _meta}} = assigns) do
    assigns = assign(assigns, :children, children)

    ~H"""
    <blockquote class="border-l-4 border-frame-default pl-4 my-3 text-content-subtle italic">
      <.render_node :for={child <- @children} ast={child} />
    </blockquote>
    """
  end

  # Horizontal rule
  defp render_node(%{ast: {"hr", _attrs, _children, _meta}} = assigns) do
    ~H"""
    <hr class="border-frame-default my-6" />
    """
  end

  # Line break
  defp render_node(%{ast: {"br", _attrs, _children, _meta}} = assigns) do
    ~H"""
    <br />
    """
  end

  # Generic fallback for unknown elements with children
  defp render_node(%{ast: {_tag, _attrs, children, _meta}} = assigns) when is_list(children) do
    assigns = assign(assigns, :children, children)

    ~H"""
    <.render_node :for={child <- @children} ast={child} />
    """
  end

  # Fallback for any other node type
  defp render_node(assigns) do
    ~H"""
    """
  end

  # Helper to get attribute from attrs list
  defp get_attr(attrs, key, default) do
    case List.keyfind(attrs, key, 0) do
      {^key, value} -> value
      nil -> default
    end
  end

  # Helper to extract language from code class like "language-elixir"
  defp extract_language("language-" <> lang), do: lang
  defp extract_language(_), do: nil
end
