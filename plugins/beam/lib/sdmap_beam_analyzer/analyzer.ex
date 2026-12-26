# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapBeamAnalyzer.Analyzer do
  @moduledoc """
  Analyzer `beam`: turns the items of an `otp_release` source into the
  map's structure of an OTP release, as the specification's "Attributes of
  BEAM elements" describes it.

    * The release is the `artifact`, with the layout `otp-release`, its
      name and version (from `releases/<version>/<name>.rel`, for the
      version that `releases/start_erl.data` names) and its ERTS version.
    * Each application with an `.app` file is a `library`, with a
      `depends_on` link to each application it needs that the release
      holds. Applications that Erlang/OTP or Elixir ships get `otp: true`
      and no further elements.
    * The modules of the other applications are `unit`s in `namespace`s of
      their library, and their functions and macros, exported or not, and
      the bodies of their anonymous functions are `function`s with their
      first lines. The unit of a struct or exception has its `fields`, in
      the order of `defstruct`, each public and without a type, since a
      release keeps no typespecs.
    * A unit `references` every other unit of the map whose module its
      code or its literals name, such as the module of a struct it builds
      or matches, or a module it calls, as a Java class references every
      class it names.
    * Each callback of a behaviour is a `function` with the `kind`
      `callback` and no code, unless the behaviour has a function of the
      same name and arity.
    * A function `calls` the functions of the map that its code calls by
      name, and the anonymous functions it creates, in the order of the
      code. Calls in other functions that the compiler generates count as
      calls of the functions that call them. A call of a function on a
      module known only at run time (`module.fun(args)`) calls the
      callback of that name and arity, with `dispatch` and `heuristic`:
      the only one of the behaviours in the map, or else the one of the
      calling module itself.
    * An exported function `implements` the callback of the same name and
      arity of each behaviour of its module that the map holds, or
      `overrides` the behaviour's function of that name.
    * A module with a behaviour of an OTP process or application
      (`gen_server`, `gen_statem`, `gen_event`, `supervisor`,
      `application`, and Elixir's `GenServer`, `Supervisor`,
      `DynamicSupervisor` and `Application`), or with a behaviour that the
      release defines, is represented by a `component` in the layer `otp`,
      as a Spring bean represents its class: its stereotypes name the
      behaviours (`gen_server`, or `analyzer` for `SdmapSdk.Analyzer`).
    * The public API of each application is its `beam` contracts (see the
      specification's technology `beam`): an `operation` under the
      artifact for each exported function and macro and each callback,
      unless the compiler generated it (a name beginning with `__`), in
      the namespace of the application, which the function `exposes`.
    * Each function with code has its `control_flow`
      (`SdmapBeam.ControlFlow`), its calls naming the keys of the
      functions they call, unless the option `control_flow` is `false`.
    * The JSON schemas an application ships in `priv/` give `data_type`s
      of the layer `json_schema` under its library, with their fields or
      values (`SdmapBeamAnalyzer.Schemas`).
    * Each file an application ships in `priv/` is a `resource_file`
      under its library, and a module that names it with
      `@external_resource` `reads_resource` it, with `compile_time: true`
      (`SdmapBeamAnalyzer.Resources`).

  A file that cannot be read is reported as a warning and left out; the
  rest of the release is still analyzed. A module whose code cannot be
  read keeps its exported functions, without lines and calls.
  """

  @behaviour SdmapSdk.Analyzer

  alias SdmapBeam.{Atoms, Chunks, Code, Module, Term, TermText}
  alias SdmapBeamAnalyzer.{Otp, Resources, Schemas, Texts}
  alias SdmapSdk.{Analyzer.Contribution, Diagnostic, Element, Link}
  alias SdmapSpec.Contract

  @impl true
  def type, do: "beam"

  @impl true
  def sdk_version, do: "0.1.0"

  @impl true
  def requires, do: []

  @impl true
  def provides,
    do: [
      "artifact",
      "library",
      "namespace",
      "unit",
      "function",
      "component",
      "data_type",
      "resource_file",
      "depends_on",
      "calls",
      "implements",
      "overrides",
      "represents",
      "references",
      "reads_resource",
      "exposes:beam",
      "operation:beam"
    ]

  @impl true
  def reads, do: []

  @doc "Applies if the snapshot has a source of type `otp_release`."
  @impl true
  def applies?(input), do: Enum.any?(input.sources, &(&1.type == "otp_release"))

  @doc """
  Options: `control_flow` (boolean, default `true`): whether each function
  with code gets the attribute `control_flow`, its control flow as a
  graph.
  """
  @impl true
  def validate_options(options) do
    errors =
      for {key, value} <- Enum.sort(options),
          error <- option_error(key, value),
          do: error

    if errors == [], do: :ok, else: {:error, errors}
  end

  defp option_error("control_flow", value) do
    if is_boolean(value), do: [], else: [{"/control_flow", "must be true or false"}]
  end

  defp option_error(key, _value), do: [{"/" <> key, "is not an option of the beam analyzer"}]

  @impl true
  def analyze(input) do
    sources = for source <- input.sources, source.type == "otp_release", do: source
    control_flow? = Map.get(input.options, "control_flow", true)

    results =
      SdmapSdk.Analyzer.map_nested(input, sources, "releases", & &1.id, fn source, _input ->
        release(source, fn key -> input.read.(source.id, key) end, control_flow?)
      end)

    {:ok,
     %Contribution{
       elements: Enum.flat_map(results, & &1.elements),
       links: Enum.flat_map(results, & &1.links),
       diagnostics: Enum.flat_map(results, & &1.diagnostics)
     }}
  end

  ## One release

  defp release(source, read, control_flow?) do
    keys = source.items |> Enum.map(& &1.key) |> Enum.sort()

    ctx = %{
      source: source.id,
      read: read,
      control_flow: control_flow?,
      artifact: Element.new("artifact", source.id, "artifact").id
    }

    {release, release_diags} = release_attributes(keys, ctx)
    {apps, app_diags} = applications(keys, ctx)
    {modules, module_diags} = modules(keys, apps, ctx)
    {schemas, schema_diags} = Schemas.data_types(keys, apps, ctx.source, ctx.read)
    resources = Resources.files(Enum.sort_by(source.items, & &1.key), apps, ctx.source)

    reads_resource =
      Resources.links(for({app, module, _} <- modules, do: {app, module}), resources, ctx.source)

    ctx = Map.put(ctx, :callbacks, callbacks(modules))

    units =
      Enum.map(modules, fn {app, module, code} -> module_elements(app, module, code, ctx) end)

    code = Enum.flat_map(units, & &1.elements)
    namespaces = namespaces(units, ctx)
    languages = for(e <- code, e.type == "unit", layer <- e.layers, uniq: true, do: layer)

    artifact =
      Element.new("artifact", ctx.source, "artifact",
        name: release_name(release),
        layers: languages,
        attributes: Map.put(release, "layout", "otp-release")
      )

    components = components(units, ctx)
    {api, exposes} = api(units, ctx)

    %{
      elements:
        [artifact] ++
          Enum.map(apps, & &1.element) ++
          namespaces ++
          code ++ Enum.map(components, &elem(&1, 0)) ++ api ++ schemas ++ resources,
      links:
        depends_on(apps) ++
          calls(units, code, ctx) ++
          implements(units, code) ++
          references(units) ++ Enum.map(components, &elem(&1, 1)) ++ exposes ++ reads_resource,
      diagnostics:
        release_diags ++ app_diags ++ module_diags ++ schema_diags ++ no_applications(apps, ctx)
    }
  end

  defp release_name(%{"release" => name, "version" => version}), do: name <> " " <> version
  defp release_name(%{"version" => version}), do: "release " <> version
  defp release_name(_release), do: "release"

  defp warning(ctx, code, message, key),
    do: Diagnostic.warning(code, message, %{"source" => ctx.source, "item" => key})

  defp no_applications([], ctx),
    do: [
      Diagnostic.warning(
        :no_applications,
        "the release has no application with an .app file in lib/*/ebin",
        %{"source" => ctx.source}
      )
    ]

  defp no_applications(_apps, _ctx), do: []

  # The versions from start_erl.data, and the name from the .rel file of
  # that release version.
  defp release_attributes(keys, ctx) do
    key = "releases/start_erl.data"

    with true <- key in keys,
         {:ok, data} <- ctx.read.(key),
         [erts, version] <- String.split(String.trim(data)) do
      base = %{"erts_version" => erts, "version" => version}

      rel =
        Enum.find(
          keys,
          &(Path.dirname(&1) == "releases/" <> version and Path.extname(&1) == ".rel")
        )

      case rel && rel_name(rel, ctx) do
        nil ->
          {base, []}

        {:ok, name} ->
          {Map.put(base, "release", name), []}

        :error ->
          {base,
           [
             warning(
               ctx,
               :unreadable_release,
               "the .rel file is not a release resource file",
               rel
             )
           ]}
      end
    else
      false ->
        {%{}, []}

      _ ->
        {%{},
         [
           warning(
             ctx,
             :unreadable_release,
             "start_erl.data does not hold an ERTS version and a release version",
             key
           )
         ]}
    end
  end

  defp rel_name(key, ctx) do
    with {:ok, text} <- ctx.read.(key),
         {:ok, [{:tuple, [{:atom, "release"}, {:tuple, [name, _version]} | _]}]} <-
           TermText.read(text),
         {:ok, name} <- Term.text(name) do
      {:ok, name}
    else
      _ -> :error
    end
  end

  ## Applications

  defp applications(keys, ctx) do
    results =
      for key <- keys, [_, dir, file] <- [Regex.run(~r{^lib/([^/]+)/ebin/([^/]+)\.app$}, key)] do
        case application(key, dir, file, ctx) do
          {:ok, app} ->
            {:ok, app}

          :error ->
            {:error,
             warning(
               ctx,
               :unreadable_application,
               "the .app file is not an application resource file",
               key
             )}
        end
      end

    {for({:ok, app} <- results, do: app), for({:error, d} <- results, do: d)}
  end

  defp application(key, dir, file, ctx) do
    with {:ok, text} <- ctx.read.(key),
         {:ok, [{:tuple, [{:atom, "application"}, {:atom, name}, props]}]} when is_list(props) <-
           TermText.read(text),
         true <- name == file do
      props = Map.new(for {:tuple, [{:atom, k}, v]} <- props, do: {k, v})
      version = text_of(props["vsn"])

      needs =
        Enum.uniq(atoms_of(props["applications"]) ++ atoms_of(props["included_applications"]))

      otp? = Otp.app?(name)

      attributes =
        Map.reject(
          %{
            "path" => "lib/" <> dir,
            "application" => name,
            "version" => version,
            "description" => text_of(props["description"]),
            "applications" => Enum.sort(needs),
            "otp" => if(otp?, do: true),
            "shown_in" => if(otp?, do: "Erlang/OTP and Elixir")
          },
          fn {_k, v} -> v in [nil, []] end
        )

      element =
        Element.new("library", ctx.source, "path:lib/" <> dir,
          name: Enum.join(Enum.reject([name, version], &is_nil/1), " "),
          parent: ctx.artifact,
          layers: ["libraries"],
          attributes: attributes
        )

      {:ok,
       %{
         name: name,
         dir: dir,
         otp?: otp?,
         needs: needs,
         modules: atoms_of(props["modules"]),
         element: element
       }}
    else
      _ -> :error
    end
  end

  defp text_of(nil), do: nil

  defp text_of(term) do
    case Term.text(term) do
      {:ok, text} -> text
      :error -> nil
    end
  end

  defp atoms_of(list) when is_list(list), do: for({:atom, name} <- list, do: name)
  defp atoms_of(_term), do: []

  defp depends_on(apps) do
    by_name = Map.new(apps, &{&1.name, &1.element.id})

    for app <- apps, need <- app.needs, to = by_name[need], to != nil, to != app.element.id do
      Link.new("depends_on", app.element.id, to, %{})
    end
  end

  ## Modules

  # The modules of the applications that Erlang/OTP and Elixir do not
  # ship, each once: a module that two applications hold is kept in the
  # first one by path.
  # The BEAM files are read on all schedulers, each in a process of its
  # own, and their results kept in the order of the keys.
  defp modules(keys, apps, ctx) do
    results =
      for(
        app <- apps,
        not app.otp?,
        key <- keys,
        Path.dirname(key) == "lib/" <> app.dir <> "/ebin",
        Path.extname(key) == ".beam",
        do: {app, key}
      )
      |> SdmapSdk.Parallel.stream(fn {app, key} -> module(app, key, ctx) end)
      |> Enum.to_list()

    {modules, duplicates} =
      for({:ok, app, key, module, code} <- results, do: {app, key, module, code})
      |> Enum.reduce({[], MapSet.new(), []}, fn {_app, key, module, _} = m, {kept, seen, dups} ->
        if MapSet.member?(seen, module.name),
          do:
            {kept, seen,
             [
               warning(
                 ctx,
                 :duplicate_module,
                 "the module #{module.name} is also in another application",
                 key
               )
               | dups
             ]},
          else: {[m | kept], MapSet.put(seen, module.name), dups}
      end)
      |> then(fn {kept, _seen, dups} -> {Enum.reverse(kept), Enum.reverse(dups)} end)

    unlisted =
      for {app, key, module, _code} <- modules,
          atom_name(module) not in app.modules,
          do:
            warning(
              ctx,
              :unlisted_module,
              "the module #{module.name} is not listed in the modules of #{app.name}.app",
              key
            )

    errors = for {:error, d} <- results, do: d
    code_errors = for {_app, _key, _module, {:error, d}} <- modules, do: d

    {for({app, _key, module, code} <- modules, do: {app, module, code}),
     errors ++ code_errors ++ duplicates ++ unlisted}
  end

  defp module(app, key, ctx) do
    with {:ok, binary} <- ctx.read.(key),
         {:ok, module} <- Module.read(binary) do
      {:ok, app, key, module, code(binary, module.language, key, ctx)}
    else
      {:error, %Diagnostic{} = d} ->
        {:error, d}

      {:error, reason} ->
        {:error,
         warning(ctx, :unreadable_module, "the BEAM file cannot be read: #{reason(reason)}", key)}
    end
  end

  # The functions of a module's code, or a warning if it cannot be read.
  defp code(binary, language, key, ctx) do
    with {:ok, chunks} <- Chunks.read(binary),
         {:ok, atoms} <- Atoms.read(chunks),
         {:ok, functions} <-
           Code.read(chunks, atoms, control_flow: if(ctx.control_flow, do: language)) do
      {:ok, functions}
    else
      {:error, reason} ->
        {:error,
         warning(
           ctx,
           :unreadable_code,
           "the code of the BEAM file cannot be read: #{reason(reason)}; " <>
             "only its exported functions are in the map",
           key
         )}
    end
  end

  defp atom_name(%Module{language: :elixir, name: name}), do: "Elixir." <> name
  defp atom_name(%Module{name: ":" <> name}), do: name
  defp atom_name(%Module{name: name}), do: name

  defp reason({:missing_chunk, id}), do: "it has no #{id} chunk"
  defp reason({:attributes, _}), do: "its attributes are malformed"
  defp reason(:compressed), do: "it is compressed"

  defp reason({:unknown_opcode, n}),
    do: "it uses the opcode #{n}, which is newer than this analyzer"

  defp reason(reason), do: to_string(reason) |> String.replace("_", " ")

  defp module_elements(app, module, code, ctx) do
    language = Atom.to_string(module.language)
    namespace = namespace_key(app, module.name)

    unit =
      Element.new("unit", ctx.source, module.name,
        name: module.name |> String.trim_leading(":") |> String.split(".") |> List.last(),
        parent: Element.new("namespace", ctx.source, namespace).id,
        layers: [language],
        attributes:
          Map.reject(
            %{
              "kind" => module.kind,
              "behaviours" => module.behaviours,
              "fields" => for(f <- module.fields, do: %{"name" => f, "access" => ["public"]}),
              "source_file" => module.source_file
            },
            fn {_k, v} -> v in [nil, []] end
          )
      )

    exported = MapSet.new(module.functions, &{&1.name, &1.arity, &1.kind})

    functions =
      for f <- functions(module, code) do
        signature = "#{f.name}/#{f.arity}"

        access =
          cond do
            f.kind == :anonymous -> ["private", "synthetic"]
            {f.name, f.arity, f.kind} in exported -> ["public"]
            true -> ["private"]
          end

        Element.new("function", ctx.source, module.name <> "#" <> signature,
          name: display_name(f),
          parent: unit.id,
          layers: [language],
          attributes:
            Map.reject(
              %{
                "kind" => Atom.to_string(f.kind),
                "name" => f.name,
                "arity" => f.arity,
                "access" => access,
                "line" => f.line,
                "control_flow" => control_flow(f[:control_flow], module, ctx)
              },
              fn {_k, v} -> v == nil end
            )
        )
      end

    written = MapSet.new(functions, &{&1.attributes["name"], &1.attributes["arity"]})

    callbacks =
      for c <- Enum.uniq_by(module.callbacks, &{&1.name, &1.arity}),
          {c.name, c.arity} not in written do
        Element.new("function", ctx.source, key(module.name, c.name, c.arity),
          name: "#{c.name}/#{c.arity}",
          parent: unit.id,
          layers: [language],
          attributes:
            Map.reject(
              %{
                "kind" => "callback",
                "name" => c.name,
                "arity" => c.arity,
                "access" => ["public"],
                "optional" => c.optional,
                "macro" => c.kind == :macro
              },
              fn {_k, v} -> v == false end
            )
        )
      end

    %{
      namespace: namespace,
      library: app.element.id,
      application: app.name,
      language: language,
      module: module.name,
      info: module,
      code: code,
      elements: [unit | functions ++ callbacks]
    }
  end

  # The functions and macros of a module as written in the source, each
  # with its first line: from its code, or its exported ones without
  # lines if the code cannot be read.
  defp functions(module, {:ok, code}) do
    for %{name: name, arity: arity, line: line} = f <- code,
        element?(name, arity),
        {name, arity, kind} <- [written(name, arity)] do
      %{name: name, arity: arity, kind: kind, line: line, control_flow: f[:control_flow]}
    end
    |> Enum.uniq_by(&{&1.name, &1.arity, &1.kind})
    |> Enum.sort_by(&{&1.name, &1.arity, &1.kind})
    |> then(fn functions -> if functions == [], do: exported(module), else: functions end)
  end

  defp functions(module, {:error, _}), do: exported(module)

  defp exported(module), do: Enum.map(module.functions, &Map.put(&1, :line, nil))

  # A function's name and arity as written in the source: a macro is
  # compiled to `MACRO-<name>` with one more argument.
  # The body of an anonymous function keeps the name the compiler gives
  # it, such as `-run/2-fun-0-`.
  defp written("MACRO-" <> name, arity) when arity >= 1, do: {name, arity - 1, :macro}

  defp written(name, arity) do
    if anonymous(name), do: {name, arity, :anonymous}, else: {name, arity, :function}
  end

  # The name of an element: `run/2`, or `fn 0 in run/2` for the body of an
  # anonymous function, after the function it is written in.
  defp display_name(%{kind: :anonymous, name: name}) do
    {outer, outer_arity, n} = anonymous(name)
    {outer, outer_arity, _kind} = written(outer, outer_arity)
    "fn #{n} in #{outer}/#{outer_arity}"
  end

  defp display_name(f), do: "#{f.name}/#{f.arity}"

  # The function an anonymous function is written in and its number, from
  # its name, such as `-run/2-fun-0-`.
  defp anonymous(name) do
    case Regex.run(~r{\A-(.+)/(\d+)-fun-(\d+)-\z}s, name, capture: :all_but_first) do
      [outer, arity, n] -> {outer, String.to_integer(arity), String.to_integer(n)}
      nil -> nil
    end
  end

  # Whether a function of the code has an element: the functions and
  # macros of the source and the bodies of anonymous functions, not the
  # other functions that the compiler generates (see the specification).
  defp element?(name, arity),
    do:
      anonymous(name) != nil or
        (not String.starts_with?(name, "-") and
           {name, arity} not in [
             {"module_info", 0},
             {"module_info", 1},
             {"__info__", 1},
             {"behaviour_info", 1}
           ])

  ## Control flow

  # The control flow of a function, each call naming the key of the
  # function it calls.
  defp control_flow(nil, _module, _ctx), do: nil

  defp control_flow(flow, module, ctx) do
    nodes = Enum.map(flow["nodes"], &flow_node(&1, module.name, ctx))
    %{flow | "nodes" => Texts.put(nodes, module.language, module.name)}
  end

  defp flow_node(%{"call" => {:dynamic, name, arity}} = node, module, ctx) do
    node = node |> Map.delete("call") |> Map.put("dynamic", "#{name}/#{arity}")

    case dynamic(ctx.callbacks, module, name, arity) do
      nil -> node
      key -> Map.merge(node, %{"method" => key, "dispatch" => true, "heuristic" => true})
    end
  end

  defp flow_node(%{"call" => call} = node, module, _ctx) do
    key =
      case call do
        {:remote, target, name, arity} -> key(Module.name(target), name, arity)
        {_kind, name, arity} -> key(module, name, arity)
      end

    node |> Map.delete("call") |> Map.put("method", key)
  end

  defp flow_node(node, _module, _ctx), do: node

  ## Calls

  # The calls links of the functions of all modules, to the functions of
  # the map that they call, ranked by the first call in the code. A link
  # to a callback that is only called on a module known at run time has
  # `dispatch` and `heuristic`; `dispatch` stays if it is also called
  # directly.
  defp calls(units, elements, ctx) do
    ids = for e <- elements, e.type == "function", into: %{}, do: {e.key, e.id}

    for %{module: module, code: {:ok, code}} <- units,
        by_name = Map.new(code, &{{&1.name, &1.arity}, &1}),
        %{name: name, arity: arity} = function <- code,
        element?(name, arity),
        from = ids[key(module, name, arity)],
        from != nil,
        called = expand(function.calls, module, by_name, MapSet.new([{name, arity}]), ctx),
        dynamic = for({:dynamic, key} <- called, into: MapSet.new(), do: key),
        direct = for(key when is_binary(key) <- called, into: MapSet.new(), do: key),
        {key, order} <-
          called
          |> Enum.map(fn
            {:dynamic, key} -> key
            key -> key
          end)
          |> Enum.filter(&Map.has_key?(ids, &1))
          |> Enum.uniq()
          |> Enum.with_index() do
      attributes =
        cond do
          key not in dynamic -> %{"order" => order}
          key in direct -> %{"order" => order, "dispatch" => true}
          true -> %{"order" => order, "dispatch" => true, "heuristic" => true}
        end

      Link.new("calls", from, ids[key], attributes)
    end
  end

  # The keys of the functions that calls name, in order, and
  # `{:dynamic, key}` for the callback that a call on a module known
  # only at run time reaches; creating an anonymous function calls it,
  # and the calls of another generated function count at the place where
  # it is called.
  defp expand(calls, module, by_name, seen, ctx) do
    Enum.flat_map(calls, fn
      {kind, name, arity} when kind in [:local, :fun] ->
        cond do
          element?(name, arity) ->
            [key(module, name, arity)]

          MapSet.member?(seen, {name, arity}) ->
            []

          true ->
            seen = MapSet.put(seen, {name, arity})
            inline(by_name[{name, arity}], module, by_name, seen, ctx)
        end

      {:remote, target, name, arity} ->
        [key(Module.name(target), name, arity)]

      {:dynamic, name, arity} ->
        case dynamic(ctx.callbacks, module, name, arity) do
          nil -> []
          key -> [{:dynamic, key}]
        end
    end)
  end

  # The behaviours of the map that have a callback (not a macro), for
  # each name and arity.
  defp callbacks(modules) do
    for {_app, module, _code} <- modules,
        %{kind: :function, name: name, arity: arity} <- module.callbacks,
        uniq: true do
      {{name, arity}, module.name}
    end
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
  end

  # The key of the callback that a call of `name/arity` on a module known
  # only at run time reaches: the only one of that name and arity of the
  # behaviours in the map, or else the one of the calling module, or nil.
  defp dynamic(callbacks, module, name, arity) do
    case Map.get(callbacks, {name, arity}, []) do
      [behaviour] -> key(behaviour, name, arity)
      behaviours -> if module in behaviours, do: key(module, name, arity)
    end
  end

  ## Implements

  # From each exported function of a module to the callback of the same
  # name, arity and kind of each behaviour of the module in the map: an
  # implements link to the callback, or an overrides link to the function
  # of the behaviour that has its name.
  defp implements(units, elements) do
    ids = for e <- elements, e.type == "function", into: %{}, do: {e.key, e}

    callbacks =
      Map.new(
        units,
        &{&1.module, MapSet.new(&1.info.callbacks, fn c -> {c.name, c.arity, c.kind} end)}
      )

    for %{module: module, info: info} <- units,
        behaviour <- info.behaviours,
        Map.has_key?(callbacks, behaviour),
        %{name: name, arity: arity, kind: kind} <- info.functions,
        {name, arity, kind} in callbacks[behaviour],
        from = ids[key(module, name, arity)],
        to = ids[key(behaviour, name, arity)],
        from != nil and to != nil do
      type = if to.attributes["kind"] == "callback", do: "implements", else: "overrides"
      Link.new(type, from.id, to.id)
    end
  end

  # A link from each unit to every other unit of the map whose module its
  # code or its literals name, in the order of the modules, then of the
  # names.
  defp references(units) do
    ids = Map.new(units, fn %{info: info, elements: [unit | _]} -> {atom_name(info), unit.id} end)

    for %{info: info, elements: [unit | _]} <- units,
        name <- info.named,
        to = ids[name],
        to != nil,
        do: Link.new("references", unit.id, to)
  end

  ## Components

  # The behaviours of OTP processes and applications, each with the
  # stereotype of its components.
  @processes %{
    "gen_server" => "gen_server",
    "GenServer" => "gen_server",
    "gen_statem" => "gen_statem",
    "gen_event" => "gen_event",
    "supervisor" => "supervisor",
    "Supervisor" => "supervisor",
    "DynamicSupervisor" => "supervisor",
    "application" => "application",
    "Application" => "application"
  }

  # A component for each module with a behaviour of an OTP process or
  # application or one that the release defines, which represents the
  # module.
  defp components(units, ctx) do
    own =
      for %{module: module, info: %{kind: "behaviour"}} <- units, into: MapSet.new(), do: module

    for %{module: module, info: info, elements: [unit | _]} <- units,
        behaviours =
          Enum.filter(info.behaviours, &(Map.has_key?(@processes, &1) or &1 in own)),
        behaviours != [] do
      component =
        Element.new("component", ctx.source, module,
          name: String.trim_leading(module, ":"),
          parent: ctx.artifact,
          layers: ["otp"],
          attributes: %{
            "framework" => "beam",
            "stereotypes" => behaviours |> Enum.map(&stereotype/1) |> Enum.uniq() |> Enum.sort(),
            "behaviours" => behaviours
          }
        )

      {component, Link.new("represents", component.id, unit.id)}
    end
  end

  # `gen_server` for `GenServer`, `analyzer` for `SdmapSdk.Analyzer`.
  defp stereotype(behaviour) do
    Map.get_lazy(@processes, behaviour, fn ->
      behaviour
      |> String.trim_leading(":")
      |> String.split(".")
      |> List.last()
      |> Macro.underscore()
    end)
  end

  ## Public API

  # The `beam` contracts of the applications' public API: an operation for
  # each exported function and macro and each callback that the compiler
  # did not generate, which the function exposes.
  defp api(units, ctx) do
    for unit <- units, %Element{type: "function"} = f <- unit.elements, api?(f) do
      %{"name" => name, "arity" => arity, "kind" => kind} = f.attributes
      address = Contract.beam_address(unit.module, name, arity)

      operation =
        Element.new("operation", ctx.source, Contract.key("beam", unit.application, address),
          name: api_name(unit, name, arity),
          parent: ctx.artifact,
          layers: [unit.language],
          attributes: %{
            "contract" => Contract.attribute("call", "beam", unit.application, address),
            "beam" =>
              Map.reject(
                %{
                  "module" => unit.module,
                  "function" => name,
                  "arity" => arity,
                  "macro" => kind == "macro" or f.attributes["macro"] == true,
                  "callback" => kind == "callback"
                },
                fn {_k, v} -> v == false end
              )
          }
        )

      {operation, Link.new("exposes", f.id, operation.id)}
    end
    |> Enum.unzip()
  end

  defp api?(%Element{attributes: %{"access" => ["public"], "kind" => kind, "name" => name}}),
    do: kind in ["function", "macro", "callback"] and not String.starts_with?(name, "__")

  defp api?(_function), do: false

  # `SdmapSdk.Element.new/3` in Elixir, `lists:map/2` in Erlang.
  defp api_name(%{language: "erlang", module: module}, name, arity),
    do: "#{String.trim_leading(module, ":")}:#{name}/#{arity}"

  defp api_name(unit, name, arity), do: "#{unit.module}.#{name}/#{arity}"

  defp inline(nil, _module, _by_name, _seen, _ctx), do: []

  defp inline(function, module, by_name, seen, ctx),
    do: expand(function.calls, module, by_name, seen, ctx)

  defp key(module, name, arity) do
    {name, arity, _kind} = written(name, arity)
    module <> "#" <> name <> "/" <> Integer.to_string(arity)
  end

  # The application, `/`, and the module name up to its last `.`.
  defp namespace_key(app, name) do
    prefix =
      case String.split(name, ".") do
        [_] -> "(default namespace)"
        parts -> parts |> Enum.drop(-1) |> Enum.join(".")
      end

    app.name <> "/" <> prefix
  end

  # One namespace for each namespace key of the units, in the library of
  # its application, with the languages of its units as layers.
  defp namespaces(units, ctx) do
    for {{key, library}, of_key} <- Enum.group_by(units, &{&1.namespace, &1.library}) do
      [_app, prefix] = String.split(key, "/", parts: 2)
      layers = of_key |> Enum.map(& &1.language) |> Enum.uniq()
      Element.new("namespace", ctx.source, key, name: prefix, parent: library, layers: layers)
    end
  end
end
