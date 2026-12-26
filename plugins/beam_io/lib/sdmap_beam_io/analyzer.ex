# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapBeamIo.Analyzer do
  @moduledoc """
  Analyzer `beam_io`: the files and folders that the Elixir and Erlang
  functions of each OTP release the `beam` analyzer found read and write,
  and the environment variables they read, through the standard library
  (`SdmapBeamIo.Apis`).

  It reads again the BEAM files of the functions that call such a
  function, with the texts of their data flow (`SdmapBeam.ControlFlow`),
  which never go into the map. The path of a file is what the code
  builds: texts stay, `<>`, interpolation, `Path.join`, `Path.expand`,
  `filename:join` and `++` are followed, and a value computed at run time
  becomes `{}`. A path that the function gets as a parameter is looked up
  in its callers (the `beam` analyzer's `calls` links), up to
  #{3} levels, one path per call (`SdmapBeam.Texts.trace/4`). Nothing is
  executed.

  As for Java (`java_io`), the path in its canonical form gives a
  `dataset` of the technology `file` with the namespace `null`
  (`SdmapFiles.contract/3`): a path whose file name is fixed is the
  contract; a path whose file name varies stands for its folder, with the
  file name as one of its `file.patterns`; a folder the code lists or
  removes is the folder. The function links to it with `reads` or
  `writes`, with `heuristic: true` and the source `lines` of the calls. A
  path without any segment free of wildcards gives no contract but the
  warning `unresolved_file_path`. A function with more than #{64} paths,
  or a path of more than #{1000} bytes, keeps the first #{64} paths and
  leaves out the long ones, with the warning `file_path_limit`.

  An environment variable that the code names with a constant is a
  `config_source` of the technology `env`, with the release's name as its
  namespace and `secret: true` if its name is that of a secret
  (`SdmapSpec.ConfigValue.secret_key?/1`). Only the name is read, never a
  value. The function `requires` it, with `heuristic: true`, and
  `optional: true` if every read of it has a default.

  The commands of a program that a public `main/1` starts are `operation`s
  of the technology `cli`, and their options `config_source`s of the
  technology `argument` (`SdmapBeamIo.Cli`).

  The option `schemas` says which JSON schema the content of a file
  follows, as an editor's `fileMatch` does: an object from the address of
  a file of the releases (such as `config.json` or `{}/manifest.json`) to
  the `$id` of a schema whose `data_type` the map holds (layer
  `json_schema`). Each file with such an address `carries` that data
  type. An address that no file of the releases has, or a schema that the
  map does not hold, is a warning. A file's content cannot tell its
  schema, so without the option, files carry nothing.
  """

  @behaviour SdmapSdk.Analyzer

  alias SdmapBeam.{Atoms, Chunks, Code, Module, Texts}
  alias SdmapBeamIo.{Apis, Cli, Config}
  alias SdmapSdk.{Analyzer.Contribution, Diagnostic, Element, Link}
  alias SdmapSpec.{ConfigValue, Contract}

  @depth 3
  @max_path_bytes 1000

  @impl true
  def type, do: "beam_io"

  @impl true
  def sdk_version, do: "0.1.0"

  @impl true
  def requires, do: ["beam"]

  @impl true
  def provides,
    do: [
      "binds:env",
      "config_property",
      "config_source:argument",
      "config_source:env",
      "dataset:file",
      "exposes:cli",
      "operation:cli",
      "reads:file",
      "reads_config",
      "requires:argument",
      "requires:env",
      "writes:file",
      "carries:file"
    ]

  @impl true
  def reads, do: ["artifact", "calls", "data_type", "function", "library", "namespace", "unit"]

  @doc """
  Applies if a function of the map reads or writes a file, reads the
  environment or the configuration, or may start a program
  (`SdmapBeamIo.Cli.entry?/1`), or if a release has a configuration
  (`releases/<version>/sys.config` or `runtime.exs`).
  """
  @impl true
  def applies?(input) do
    Enum.any?(
      input.sources,
      &(&1.type == "otp_release" and Enum.any?(&1.items, fn i -> config_file?(i.key) end))
    ) or
      Enum.any?(input.elements, &(targets(&1) != [] or Config.reads?(&1) or Cli.entry?(&1)))
  end

  defp config_file?(key),
    do:
      match?(
        ["releases", _, name] when name in ["sys.config", "runtime.exs"],
        String.split(key, "/")
      )

  @doc """
  Options: `schemas` (object): for the address of a file, the `$id` of the
  JSON schema its content follows.
  """
  @impl true
  def validate_options(options) do
    errors =
      for {key, value} <- Enum.sort(options),
          error <- option_error(key, value),
          do: error

    if errors == [], do: :ok, else: {:error, errors}
  end

  defp option_error("schemas", schemas) when is_map(schemas) do
    for {address, id} <- Enum.sort(schemas),
        address == "" or not is_binary(id) or id == "",
        do:
          {"/schemas/" <> escape(address), "must map a file address to the $id of a JSON schema"}
  end

  defp option_error("schemas", _schemas),
    do: [{"/schemas", "must be an object from file addresses to the $ids of JSON schemas"}]

  defp option_error(key, _value), do: [{"/" <> key, "is not an option of the beam_io analyzer"}]

  defp escape(name), do: name |> String.replace("~", "~0") |> String.replace("/", "~1")

  @impl true
  def analyze(input) do
    releases = for source <- input.sources, source.type == "otp_release", do: source.id
    by_id = Map.new(input.elements, &{&1.id, &1})

    callers =
      input.links
      |> Enum.filter(&(&1.type == "calls"))
      |> Enum.group_by(& &1.to, & &1.from)
      |> Map.new(fn {to, from} -> {to, from |> Enum.uniq() |> Enum.sort()} end)

    known = MapSet.new(input.elements, & &1.id)

    results =
      for artifact <-
            input.elements
            |> Enum.filter(&(&1.type == "artifact" and &1.source in releases))
            |> Enum.sort_by(& &1.id) do
        functions =
          input.elements
          |> Enum.filter(&(&1.source == artifact.source and targets(&1) != []))
          |> Enum.sort_by(& &1.id)

        ctx = %{
          artifact: artifact,
          by_id: by_id,
          callers: callers,
          known: known,
          read: input.read
        }

        config = config(artifact, input, ctx)
        release = analyze_release(functions, Map.put(ctx, :config_envs, config.envs))
        cli = Cli.contribution(artifact, input.elements, by_id, input.read)

        %{
          release
          | elements:
              release.elements ++
                Enum.reject(cli.elements ++ config.elements, &MapSet.member?(known, &1.id)),
            links: release.links ++ cli.links ++ config.links,
            diagnostics: release.diagnostics ++ config.diagnostics
        }
      end

    elements = results |> Enum.flat_map(& &1.elements) |> Enum.uniq_by(& &1.id)
    artifacts = for e <- input.elements, e.type == "artifact", e.source in releases, do: e.id

    {carries, unknown} =
      carries(Map.get(input.options, "schemas", %{}), input.elements ++ elements, artifacts)

    {:ok,
     %Contribution{
       elements: elements,
       links: Enum.uniq_by(Enum.flat_map(results, & &1.links) ++ carries, &Link.sort_key/1),
       diagnostics: Enum.flat_map(results, & &1.diagnostics) ++ unknown
     }}
  end

  ## Configuration

  defp config(artifact, input, ctx) do
    items =
      Enum.find_value(input.sources, [], &(&1.id == artifact.source and &1.items))

    functions =
      Enum.filter(
        input.elements,
        &(&1.source == artifact.source and &1.type == "function" and Config.reads?(&1))
      )

    namespace = Contract.namespace(artifact.attributes["release"])
    env_id = &env_source(artifact, namespace, &1).id
    Config.contribution(artifact, items, Enum.sort_by(functions, & &1.id), ctx.read, env_id)
  end

  ## Schemas of files

  # The `carries` links that the option `schemas` gives: from each file of
  # the releases with one of its addresses to the data type of the JSON
  # schema with that $id; a warning for an address or a schema that the
  # map does not have.
  defp carries(schemas, _elements, _artifacts) when map_size(schemas) == 0, do: {[], []}

  defp carries(schemas, elements, artifacts) do
    artifacts = MapSet.new(artifacts)

    files =
      elements
      |> Enum.filter(
        &(&1.type == "dataset" and MapSet.member?(artifacts, &1.parent) and
            get_in(&1.attributes, ["contract", "technology"]) == "file")
      )
      |> Enum.uniq_by(& &1.id)
      |> Enum.group_by(&get_in(&1.attributes, ["contract", "address"]))

    types =
      elements
      |> Enum.filter(&(&1.type == "data_type" and String.starts_with?(&1.key, "json_schema ")))
      |> Enum.sort_by(& &1.id)
      |> Enum.reduce(%{}, fn e, acc ->
        Map.put_new(acc, String.trim_leading(e.key, "json_schema "), e)
      end)

    results =
      for {address, id} <- Enum.sort(schemas) do
        location = %{"option" => "/schemas/" <> escape(address)}

        case {Map.get(files, address, []), types[id]} do
          {[], _} ->
            {[],
             [
               Diagnostic.warning(
                 :unknown_file,
                 "no file of the releases has the address #{address}",
                 location
               )
             ]}

          {_, nil} ->
            {[],
             [Diagnostic.warning(:unknown_schema, "the map holds no JSON schema #{id}", location)]}

          {files, type} ->
            {for(f <- files, do: Link.new("carries", f.id, type.id, %{})), []}
        end
      end

    {Enum.flat_map(results, &elem(&1, 0)), Enum.flat_map(results, &elem(&1, 1))}
  end

  ## Which functions

  # A map, so that looking a key up does not walk a list: every call of
  # every function is looked up.
  @targets Map.new(Apis.file_keys() ++ Apis.env_keys(), &{&1, true})

  # The keys of the functions of files and the environment that a function
  # of the map calls, from the `beam` analyzer's control flow.
  defp targets(%Element{type: "function", attributes: %{"control_flow" => %{"nodes" => nodes}}})
       when is_list(nodes) do
    for %{"kind" => "call", "method" => key} <- nodes, is_map_key(@targets, key), do: key
  end

  defp targets(_element), do: []

  ## One release

  defp analyze_release(functions, ctx) do
    flows = if functions == [], do: %{}, else: read_flows(Enum.map(functions, & &1.id), %{}, ctx)
    sites = sites(functions, flows, ctx)
    flows = callers_flows(sites, flows, ctx)
    callers = &callers(&1, &2, flows, ctx)

    {files, limits} =
      sites
      |> Enum.filter(&Map.has_key?(&1, :texts))
      |> Enum.group_by(& &1.function)
      |> Enum.sort_by(fn {f, _} -> f.id end)
      |> Enum.map_reduce([], fn {function, uses}, limits ->
        paths(function, uses, callers, limits)
      end)

    files = List.flatten(files)
    envs = for %{env: _} = site <- sites, do: site

    file_part = file_contribution(files, ctx)
    env_part = env_contribution(envs, ctx)

    %{
      elements: file_part.elements ++ env_part.elements,
      links: file_part.links ++ env_part.links,
      diagnostics: file_part.diagnostics ++ Enum.reverse(limits)
    }
  end

  # The uses of files and the environment in the calls of the functions:
  # for a file, the texts of its path; for the environment, the name.
  defp sites(functions, flows, ctx) do
    for function <- functions,
        %{nodes: nodes} <- [flows[function.id]],
        %{"kind" => "call", "call" => call} = node <- nodes,
        key = call_key(call, function),
        site <- site(key, node, nodes),
        do: Map.merge(site, %{function: function, line: line(node), item: item(function, ctx)})
  end

  defp site(key, node, nodes) do
    from = Map.get(node, "from", [])

    case Apis.env(key) do
      nil ->
        constant = fn i -> constant(Enum.at(from, i)) end

        for use <- Apis.uses(key, constant),
            do: Map.put(use, :texts, Texts.parts(Enum.at(from, use.arg), nodes, &built/2))

      need ->
        case from do
          [%{"text" => name} | _] when name != "" -> [%{env: name, optional: need == :optional}]
          _ -> []
        end
    end
  end

  defp constant(%{"constant" => text}), do: text
  defp constant(_value), do: nil

  defp built(%{"kind" => "call", "call" => {:remote, _, _, _} = call} = node, parts),
    do: Apis.built(call_key(call, nil), Map.get(node, "from", []), parts)

  defp built(_node, _parts), do: nil

  defp line(%{"line" => line}) when is_integer(line) and line > 0, do: line
  defp line(_node), do: nil

  # The key of the function that a call names, as in the map.
  defp call_key({:remote, module, name, arity}, _function),
    do: "#{Module.name(module)}##{name}/#{arity}"

  defp call_key({:local, name, arity}, %Element{key: key}) do
    [module, _] = String.split(key, "#", parts: 2)
    "#{module}##{name}/#{arity}"
  end

  defp call_key(_call, _function), do: nil

  ## Callers

  # The control flows of the callers of the functions whose paths have
  # parameters, level by level, so that `callers/4` finds them.
  defp callers_flows(sites, flows, ctx) do
    needed =
      for %{texts: texts, function: f} <- sites,
          text <- texts,
          {:parameter, i} <- text,
          uniq: true,
          do: {f.id, i}

    Enum.reduce(1..@depth, {needed, flows}, fn _level, {needed, flows} ->
      ids = for {id, _} <- needed, c <- Map.get(ctx.callers, id, []), uniq: true, do: c
      flows = read_flows(ids, flows, ctx)

      next =
        for {id, i} <- needed,
            {caller, text} <- callers(ctx.by_id[id], i, flows, ctx),
            {:parameter, j} <- text,
            uniq: true,
            do: {caller.id, j}

      {next, flows}
    end)
    |> elem(1)
  end

  # For SdmapBeam.Texts.trace/4: each function calling `function` with
  # the texts it passes as the parameter at `index`.
  defp callers(function, index, flows, ctx) do
    for caller_id <- Map.get(ctx.callers, function.id, []),
        %{nodes: nodes, element: caller} <- [flows[caller_id]],
        %{"kind" => "call", "call" => call} = node <- nodes,
        call_key(call, caller) == function.key,
        value = Enum.at(Map.get(node, "from", []), index),
        text <- Texts.parts(value, nodes, &built/2),
        do: {caller, text}
  end

  ## Reading code

  # The control flows, with texts, of the functions with the ids `ids`
  # that `flows` does not hold yet, added to it; read on all schedulers,
  # one module in a process of its own, which gets only what it needs.
  defp read_flows(ids, flows, ctx) do
    {read, source} = {ctx.read, ctx.artifact.source}

    ids
    |> Enum.reject(&Map.has_key?(flows, &1))
    |> Enum.map(&ctx.by_id[&1])
    |> Enum.filter(&match?(%Element{type: "function"}, &1))
    |> Enum.group_by(&item(&1, ctx))
    |> Enum.reject(fn {item, _} -> item == nil end)
    |> Enum.sort_by(&elem(&1, 0))
    |> Enum.map(fn {item, [f | _] = functions} ->
      language = if "elixir" in f.layers, do: :elixir, else: :erlang
      {item, language, Map.new(functions, &{raw_name(&1), &1.id})}
    end)
    |> SdmapSdk.Parallel.stream(&read_module(&1, read, source))
    |> Enum.reduce(flows, fn read, acc ->
      Enum.reduce(read, acc, fn {id, nodes}, acc ->
        Map.put(acc, id, %{nodes: nodes, element: ctx.by_id[id]})
      end)
    end)
  end

  defp read_module({item, language, names}, read, source) do
    with {:ok, binary} <- read.(source, item),
         {:ok, chunks} <- Chunks.read(binary),
         {:ok, atoms} <- Atoms.read(chunks),
         {:ok, code} <-
           Code.read(chunks, atoms, control_flow: language, texts: true, only: Map.keys(names)) do
      for %{control_flow: %{"nodes" => nodes}} = f <- code,
          id = names[{f.name, f.arity}],
          id != nil,
          do: {id, nodes}
    else
      _ -> []
    end
  end

  # The name and arity of a function in its BEAM file: a macro is
  # `MACRO-<name>` with one more argument.
  defp raw_name(%Element{attributes: %{"kind" => "macro", "name" => name, "arity" => arity}}),
    do: {"MACRO-" <> name, arity + 1}

  defp raw_name(%Element{attributes: %{"name" => name, "arity" => arity}}), do: {name, arity}

  # The BEAM file of a function: in the ebin folder of the library of the
  # namespace of its unit.
  defp item(function, ctx) do
    with %Element{type: "unit"} = unit <- ctx.by_id[function.parent],
         %Element{type: "namespace"} = namespace <- ctx.by_id[unit.parent],
         %Element{attributes: %{"path" => path}} <- ctx.by_id[namespace.parent] do
      "#{path}/ebin/#{Cli.atom_name(unit)}.beam"
    else
      _ -> nil
    end
  end

  ## Paths

  # The paths of the uses of a function, after tracing their parameters
  # into the callers, at most `Texts.max_texts/0`; the warnings of the
  # limits in `limits`.
  defp paths(function, uses, callers, limits) do
    traced =
      for use <- uses,
          text <- use.texts,
          traced <- Texts.trace(function, text, callers, @depth),
          rendered = Texts.render(traced),
          do: {use, rendered}

    {kept, long} = Enum.split_with(traced, fn {_, r} -> byte_size(r) <= @max_path_bytes end)
    {kept, more} = Enum.split(kept, Texts.max_texts())

    limits =
      if long == [] and more == [], do: limits, else: [limit(function, uses) | limits]

    {Enum.map(kept, fn {use, rendered} -> Map.put(use, :path, path(rendered, use.form)) end),
     limits}
  end

  defp path(rendered, form) do
    with {:file, path} <- SdmapFiles.location(rendered, :file),
         {address, patterns} <- SdmapFiles.contract(path, form, []) do
      {address, patterns}
    else
      nil -> :unresolved
      _ -> :skip
    end
  end

  defp limit(function, [use | _]) do
    Diagnostic.warning(
      :file_path_limit,
      "#{function.key}: the file accesses have more than #{Texts.max_texts()} paths, or a path " <>
        "of more than #{@max_path_bytes} bytes; those beyond are left out",
      %{"source" => function.source, "item" => use.item, "element" => function.id}
    )
  end

  ## The contribution

  defp file_contribution(uses, ctx) do
    resolved = for %{path: {address, patterns}} = use <- uses, do: {address, patterns, use}
    unresolved = for %{path: :unresolved} = use <- uses, do: use

    datasets =
      resolved
      |> Enum.group_by(&elem(&1, 0))
      |> Enum.sort()
      |> Enum.map(fn {address, group} ->
        patterns = Enum.flat_map(group, &elem(&1, 1))
        {SdmapFiles.dataset(ctx.artifact, address, patterns, []), Enum.map(group, &elem(&1, 2))}
      end)

    links =
      for {element, group} <- datasets,
          {{function_id, access}, us} <-
            group |> Enum.group_by(&{&1.function.id, &1.access}) |> Enum.sort(),
          do:
            Link.new(
              if(access == :read, do: "reads", else: "writes"),
              function_id,
              element.id,
              SdmapFiles.link_attributes(Enum.map(us, & &1.line))
            )

    %{
      elements: for({e, _} <- datasets, not MapSet.member?(ctx.known, e.id), do: e),
      links: links,
      diagnostics: warnings(unresolved)
    }
  end

  defp warnings(unresolved) do
    unresolved
    |> Enum.uniq_by(&{&1.function.id, &1.line})
    |> Enum.sort_by(&{&1.function.key, &1.line || 0})
    |> Enum.map(fn u ->
      at = if u.line, do: " (line #{u.line})", else: ""

      Diagnostic.warning(
        :unresolved_file_path,
        "#{u.function.key}#{at}: the path of a file access has no constant part, so the file is not known",
        %{"source" => u.function.source, "item" => u.item, "element" => u.function.id}
      )
    end)
  end

  # The environment variables that the code reads, and those that the
  # configuration reads (`ctx.config_envs`, with whether a secret key binds
  # them), each once.
  defp env_contribution(sites, ctx) do
    namespace = Contract.namespace(ctx.artifact.attributes["release"])
    by_name = Enum.group_by(sites, & &1.env)

    sources =
      Map.keys(by_name)
      |> Enum.concat(Map.keys(ctx.config_envs))
      |> Enum.uniq()
      |> Enum.sort()
      |> Enum.map(fn name ->
        source = env_source(ctx.artifact, namespace, name)

        source =
          if ctx.config_envs[name],
            do: %{source | attributes: Map.put(source.attributes, "secret", true)},
            else: source

        {source, Map.get(by_name, name, [])}
      end)

    links =
      for {element, group} <- sources,
          {function_id, needs} <- group |> Enum.group_by(& &1.function.id) |> Enum.sort(),
          do:
            Link.new(
              "requires",
              function_id,
              element.id,
              if(Enum.all?(needs, & &1.optional),
                do: %{"heuristic" => true, "optional" => true},
                else: %{"heuristic" => true}
              )
            )

    %{
      elements: for({e, _} <- sources, not MapSet.member?(ctx.known, e.id), do: e),
      links: links
    }
  end

  defp env_source(artifact, namespace, name) do
    attributes = %{
      "contract" => Contract.attribute("configuration", "env", namespace, name),
      "env" => %{"name" => name}
    }

    Element.new("config_source", artifact.source, Contract.key("env", namespace, name),
      name: name,
      parent: artifact.id,
      layers: ["config"],
      attributes:
        if(ConfigValue.secret_key?(name),
          do: Map.put(attributes, "secret", true),
          else: attributes
        )
    )
  end
end
