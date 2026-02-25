defmodule ThinkFast.LLM.Tools do
  @moduledoc """
  Defines provider-neutral tool schemas for codebase analysis and executes
  tool calls against the Analyzer GenServer.

  The neutral format uses `input_schema` as the key for JSON Schema objects.
  Each adapter's `transform_tools/1` callback converts this to the
  provider-specific format before sending to the API.
  """

  alias ThinkFast.Codebase.Analyzer

  @max_file_content_length 4000

  @doc """
  Returns the list of tool definitions in provider-neutral format.

  Each tool has `:name`, `:description`, and `:input_schema` (JSON Schema).
  The configured adapter transforms these before sending to the API.
  """
  def definitions do
    [
      %{
        name: "search_files",
        description:
          "Search for files in the repository by filename or path keyword. " <>
            "Returns matching file paths. Use this when you know part of the filename.",
        input_schema: %{
          type: "object",
          properties: %{
            query: %{
              type: "string",
              description:
                "Keyword to search for in file paths (e.g. 'auth', 'controller', 'test')"
            }
          },
          required: ["query"]
        }
      },
      %{
        name: "grep_code",
        description:
          "Search inside file contents for a keyword, function name, module name, or pattern. " <>
            "Returns files that contain the pattern with a matching line snippet. " <>
            "Use this when you need to find where something is defined or used in the code.",
        input_schema: %{
          type: "object",
          properties: %{
            pattern: %{
              type: "string",
              description:
                "Text to search for inside file contents (e.g. 'authenticate', 'def handle_call', 'TODO')"
            }
          },
          required: ["pattern"]
        }
      },
      %{
        name: "read_file",
        description:
          "Read the full contents of a specific file in the repository. " <>
            "Use this to examine actual code when you need to make technical arguments.",
        input_schema: %{
          type: "object",
          properties: %{
            path: %{
              type: "string",
              description:
                "Relative file path from the repository root (e.g. 'lib/auth/token.ex')"
            }
          },
          required: ["path"]
        }
      },
      %{
        name: "get_file_summary",
        description:
          "Get an AI-generated analysis of a file's purpose, key functions, and architectural role. " <>
            "Use this when you want a quick understanding of a file without reading all the code.",
        input_schema: %{
          type: "object",
          properties: %{
            path: %{
              type: "string",
              description:
                "Relative file path from the repository root (e.g. 'lib/auth/token.ex')"
            }
          },
          required: ["path"]
        }
      }
    ]
  end

  @doc """
  Execute a tool call against the Analyzer.
  Returns a string result suitable for inclusion in a tool_result content block.
  """
  def execute("search_files", %{"query" => query}, analyzer_pid) do
    results = Analyzer.search(analyzer_pid, query)
    paths = results |> Enum.map(& &1.path) |> Enum.take(15)
    Jason.encode!(%{files: paths, count: length(paths)})
  end

  def execute("grep_code", %{"pattern" => pattern}, analyzer_pid) do
    results = Analyzer.grep(analyzer_pid, pattern)
    entries = Enum.map(results, fn r -> %{path: r.path, match: r.snippet} end)
    Jason.encode!(%{matches: entries, count: length(entries)})
  end

  def execute("read_file", %{"path" => path}, analyzer_pid) do
    case Analyzer.read_file(analyzer_pid, path) do
      {:ok, contents} -> truncate(contents, @max_file_content_length)
      {:error, _} -> Jason.encode!(%{error: "File not found: #{path}"})
    end
  end

  def execute("get_file_summary", %{"path" => path}, analyzer_pid) do
    case Analyzer.analyze(analyzer_pid, path) do
      {:ok, summary} -> summary
      {:error, reason} -> Jason.encode!(%{error: "Could not analyze: #{inspect(reason)}"})
    end
  end

  def execute(unknown_tool, _input, _analyzer_pid) do
    Jason.encode!(%{error: "Unknown tool: #{unknown_tool}"})
  end

  @doc """
  Returns tool-use instructions for the system prompt, scaled by ai_proficiency.
  """
  def tool_instructions(ai_proficiency) when ai_proficiency >= 0.8 do
    """
    ## Codebase tools
    You have access to code analysis tools. Use them strategically — search for relevant files, \
    read the actual code, and analyze key modules before forming your opinion. \
    When you make a claim about the code, back it up by reading the file first. \
    Reference specific lines, functions, or patterns you found.
    """
    |> String.trim()
  end

  def tool_instructions(ai_proficiency) when ai_proficiency >= 0.5 do
    """
    ## Codebase tools
    You can search and read files from the codebase. Look up specific files when the topic \
    requires code-level detail. Don't guess about code structure — use the tools to verify.
    """
    |> String.trim()
  end

  def tool_instructions(_ai_proficiency) do
    """
    ## Codebase tools
    You have tools to search and read code, but you're still getting comfortable with them. \
    Use them if you think they'd help, but don't worry if you're unsure what to look for.
    """
    |> String.trim()
  end

  defp truncate(text, max_length) when byte_size(text) <= max_length, do: text

  defp truncate(text, max_length) do
    String.slice(text, 0, max_length) <> "\n\n... [truncated, #{byte_size(text)} bytes total]"
  end
end
