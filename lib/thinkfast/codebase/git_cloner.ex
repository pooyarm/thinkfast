defmodule ThinkFast.Codebase.GitCloner do
  @moduledoc """
  Detects git URLs, clones public repositories to a temp directory,
  and provides cleanup for cloned repos.
  """

  require Logger

  @git_hosts ["github.com", "gitlab.com", "bitbucket.org", "codeberg.org", "sr.ht"]

  @doc "Returns `true` if the input looks like a remote git repository URL."
  @spec git_url?(String.t()) :: boolean()
  def git_url?(input) do
    cond do
      String.starts_with?(input, "git@") -> true
      String.starts_with?(input, "https://") -> https_looks_like_repo?(input)
      String.starts_with?(input, "http://") -> String.ends_with?(input, ".git")
      true -> false
    end
  end

  @doc """
  Shallow-clones a public git repository into the project's `tmp/` directory.
  Returns `{:ok, temp_dir}` on success or `{:error, reason}` on failure.
  """
  @spec clone(String.t()) :: {:ok, String.t()} | {:error, String.t()}
  def clone(url) do
    tmp_base = Path.join(Application.app_dir(:thinkfast, "../../"), "tmp/clones")
    File.mkdir_p!(tmp_base)
    dir_name = "repo_#{Base.encode16(:crypto.strong_rand_bytes(8))}"
    temp_dir = Path.join(tmp_base, dir_name)

    Logger.info("Cloning #{url} into #{temp_dir}...")

    case System.cmd("git", ["clone", "--depth", "1", url, temp_dir],
           stderr_to_stdout: true,
           env: [{"GIT_TERMINAL_PROMPT", "0"}]
         ) do
      {_output, 0} ->
        Logger.info("Clone complete: #{temp_dir}")
        {:ok, temp_dir}

      {output, _code} ->
        Logger.warning("Git clone failed for #{url}: #{output}")
        File.rm_rf(temp_dir)
        {:error, "Git clone failed: #{String.trim(output)}"}
    end
  end

  @doc "Removes a temp directory created by `clone/1`. No-op if path is nil."
  @spec cleanup(String.t() | nil) :: :ok
  def cleanup(nil), do: :ok

  def cleanup(temp_dir) do
    if String.contains?(temp_dir, "tmp/clones/") do
      Logger.info("Cleaning up cloned repo: #{temp_dir}")
      File.rm_rf(temp_dir)
    end

    :ok
  end

  @doc """
  Extracts a human-readable display name from a git URL.
  E.g. `https://github.com/user/repo.git` -> `user/repo`
  """
  @spec display_name(String.t()) :: String.t()
  def display_name(url) do
    url
    |> String.replace(~r/\.git$/, "")
    |> extract_path_segments()
  end

  defp https_looks_like_repo?(url) do
    uri = URI.parse(url)

    host_match = Enum.any?(@git_hosts, &(uri.host == &1))
    has_path = uri.path != nil and String.length(uri.path) > 1

    (host_match and has_path) or String.ends_with?(url, ".git")
  end

  defp extract_path_segments(url) do
    cond do
      String.starts_with?(url, "git@") ->
        url
        |> String.replace(~r/^git@[^:]+:/, "")

      String.starts_with?(url, "http") ->
        case URI.parse(url) do
          %{path: "/" <> path} -> path
          _ -> url
        end

      true ->
        url
    end
  end
end
