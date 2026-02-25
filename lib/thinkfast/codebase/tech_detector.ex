defmodule ThinkFast.Codebase.TechDetector do
  @moduledoc """
  Detects the tech stack of a repository by scanning for dependency
  manifest files and extracting dependency names.
  """

  @type manifest :: %{file: String.t(), type: atom(), deps: [String.t()]}
  @type result :: %{manifests: [manifest()], languages: [String.t()]}

  @manifest_parsers [
    {"mix.exs", :elixir, "Elixir", &__MODULE__.parse_mix/1},
    {"package.json", :javascript, "JavaScript", &__MODULE__.parse_package_json/1},
    {"requirements.txt", :python, "Python", &__MODULE__.parse_requirements_txt/1},
    {"pyproject.toml", :python, "Python", &__MODULE__.parse_pyproject_toml/1},
    {"go.mod", :go, "Go", &__MODULE__.parse_go_mod/1},
    {"Gemfile", :ruby, "Ruby", &__MODULE__.parse_gemfile/1},
    {"Cargo.toml", :rust, "Rust", &__MODULE__.parse_cargo_toml/1},
    {"composer.json", :php, "PHP", &__MODULE__.parse_composer_json/1},
    {"pom.xml", :java, "Java", &__MODULE__.parse_pom_xml/1},
    {"build.gradle", :java, "Java", &__MODULE__.parse_build_gradle/1}
  ]

  @doc "Scans `repo_path` for known manifest files and extracts dependencies."
  @spec detect(String.t()) :: result()
  def detect(repo_path) do
    results =
      @manifest_parsers
      |> Enum.filter(fn {file, _, _, _} -> File.exists?(Path.join(repo_path, file)) end)
      |> Enum.map(fn {file, type, language, parser} ->
        contents = File.read!(Path.join(repo_path, file))
        deps = parser.(contents)
        {%{file: file, type: type, deps: deps}, language}
      end)

    manifests = Enum.map(results, &elem(&1, 0))
    languages = results |> Enum.map(&elem(&1, 1)) |> Enum.uniq()

    %{manifests: manifests, languages: languages}
  end

  @doc "Formats a detect result into a readable string for prompts."
  @spec format_stack(result()) :: String.t()
  def format_stack(%{manifests: manifests}) when manifests == [],
    do: "No dependency manifests found."

  def format_stack(%{manifests: manifests}) do
    lines =
      Enum.map_join(manifests, "\n", fn m ->
        deps_str = Enum.join(m.deps, ", ")
        "- #{m.type} (#{m.file}): #{deps_str}"
      end)

    "Tech Stack:\n#{lines}"
  end

  # --- Manifest Parsers ---

  def parse_mix(contents) do
    Regex.scan(~r/\{:(\w+)/, contents)
    |> Enum.map(fn [_, name] -> name end)
    |> Enum.uniq()
  end

  def parse_package_json(contents) do
    case Jason.decode(contents) do
      {:ok, json} ->
        deps = Map.get(json, "dependencies", %{}) |> Map.keys()
        dev_deps = Map.get(json, "devDependencies", %{}) |> Map.keys()
        Enum.uniq(deps ++ dev_deps)

      {:error, _} ->
        []
    end
  end

  def parse_requirements_txt(contents) do
    contents
    |> String.split("\n", trim: true)
    |> Enum.reject(&String.starts_with?(&1, "#"))
    |> Enum.map(fn line ->
      line
      |> String.split(~r/[=<>!~;]/, parts: 2)
      |> hd()
      |> String.trim()
    end)
    |> Enum.reject(&(&1 == ""))
  end

  def parse_pyproject_toml(contents) do
    Regex.scan(~r/"([a-zA-Z0-9_-]+)(?:[><=!~]|$)/, contents)
    |> Enum.map(fn [_, name] -> name end)
    |> Enum.uniq()
  end

  def parse_go_mod(contents) do
    Regex.scan(~r{^\s+([a-zA-Z0-9._/-]+)\s+v}m, contents)
    |> Enum.map(fn [_, path] -> path |> String.split("/") |> List.last() end)
    |> Enum.uniq()
  end

  def parse_gemfile(contents) do
    Regex.scan(~r/gem\s+['"]([^'"]+)['"]/, contents)
    |> Enum.map(fn [_, name] -> name end)
    |> Enum.uniq()
  end

  def parse_cargo_toml(contents) do
    in_deps =
      contents
      |> String.split("\n")
      |> Enum.reduce({false, []}, fn line, {in_section, acc} ->
        cond do
          String.match?(line, ~r/^\[dependencies\]/) ->
            {true, acc}

          String.match?(line, ~r/^\[/) ->
            {false, acc}

          in_section && String.match?(line, ~r/^(\w[\w-]*)\s*=/) ->
            [_, name] = Regex.run(~r/^(\w[\w-]*)/, line)
            {true, [name | acc]}

          true ->
            {in_section, acc}
        end
      end)

    in_deps |> elem(1) |> Enum.reverse() |> Enum.uniq()
  end

  def parse_composer_json(contents) do
    case Jason.decode(contents) do
      {:ok, json} ->
        Map.get(json, "require", %{}) |> Map.keys() |> Enum.reject(&(&1 == "php"))

      {:error, _} ->
        []
    end
  end

  def parse_pom_xml(contents) do
    Regex.scan(~r/<artifactId>([^<]+)<\/artifactId>/, contents)
    |> Enum.map(fn [_, name] -> name end)
    |> Enum.uniq()
  end

  def parse_build_gradle(contents) do
    Regex.scan(~r/(?:implementation|compile|api)\s+['"]([^'"]+)['"]/, contents)
    |> Enum.map(fn [_, dep] ->
      dep |> String.split(":") |> Enum.at(1, dep)
    end)
    |> Enum.uniq()
  end
end
