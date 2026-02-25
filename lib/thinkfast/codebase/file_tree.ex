defmodule ThinkFast.Codebase.FileTree do
  @moduledoc """
  Recursively walks a repository directory, filtering out irrelevant
  directories and binary files, and produces a structured file list.
  """

  @excluded_dirs MapSet.new([
                   ".git",
                   "node_modules",
                   "_build",
                   "deps",
                   "dist",
                   ".next",
                   "__pycache__",
                   ".elixir_ls",
                   ".cache",
                   "target",
                   "build",
                   "out",
                   ".svn",
                   ".hg",
                   ".DS_Store",
                   "coverage",
                   ".nyc_output",
                   ".pytest_cache",
                   ".mypy_cache",
                   ".tox",
                   ".gradle",
                   ".idea",
                   ".vscode"
                 ])

  @binary_extensions MapSet.new([
                       ".png",
                       ".jpg",
                       ".jpeg",
                       ".gif",
                       ".ico",
                       ".webp",
                       ".svg",
                       ".woff",
                       ".woff2",
                       ".ttf",
                       ".eot",
                       ".pdf",
                       ".zip",
                       ".tar",
                       ".gz",
                       ".bz2",
                       ".xz",
                       ".lock",
                       ".beam",
                       ".so",
                       ".dylib",
                       ".dll",
                       ".exe",
                       ".mp3",
                       ".mp4",
                       ".wav",
                       ".avi",
                       ".mov"
                     ])

  @max_file_size 100_000

  @type file_entry :: %{path: String.t(), size: non_neg_integer(), extension: String.t()}

  @doc """
  Recursively walks `repo_path` and returns a sorted list of file entries.
  Paths are relative to `repo_path`.
  """
  @spec walk(String.t()) :: [file_entry()]
  def walk(repo_path) do
    repo_path
    |> do_walk("")
    |> Enum.sort_by(& &1.path)
  end

  @doc """
  Formats a file list into a readable indented tree string for prompts.
  """
  @spec format_tree([file_entry()]) :: String.t()
  def format_tree(files) do
    files
    |> Enum.group_by(fn f -> Path.dirname(f.path) end)
    |> Enum.sort_by(fn {dir, _} -> dir end)
    |> Enum.map_join("\n", fn {dir, dir_files} ->
      header = if dir == ".", do: "/", else: dir <> "/"

      file_lines =
        dir_files
        |> Enum.sort_by(& &1.path)
        |> Enum.map_join("\n", fn f ->
          name = Path.basename(f.path)
          "  #{name}"
        end)

      "#{header}\n#{file_lines}"
    end)
  end

  # --- Private ---

  defp do_walk(base_path, relative_prefix) do
    full_path =
      if relative_prefix == "", do: base_path, else: Path.join(base_path, relative_prefix)

    case File.ls(full_path) do
      {:ok, entries} ->
        Enum.flat_map(entries, fn entry ->
          relative = if relative_prefix == "", do: entry, else: Path.join(relative_prefix, entry)
          entry_full = Path.join(full_path, entry)

          cond do
            MapSet.member?(@excluded_dirs, entry) ->
              []

            File.dir?(entry_full) ->
              do_walk(base_path, relative)

            true ->
              maybe_include_file(entry_full, relative)
          end
        end)

      {:error, _} ->
        []
    end
  end

  defp maybe_include_file(full_path, relative_path) do
    ext = Path.extname(relative_path) |> String.downcase()

    if MapSet.member?(@binary_extensions, ext) do
      []
    else
      case File.stat(full_path) do
        {:ok, %{size: size}} when size <= @max_file_size ->
          [%{path: relative_path, size: size, extension: ext}]

        {:ok, _} ->
          []

        {:error, _} ->
          []
      end
    end
  end
end
