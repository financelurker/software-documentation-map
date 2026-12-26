# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJar.Analyzer do
  @moduledoc """
  Analyzer `jar`: turns the JARs of `jar` sources into the Java structure of
  the map.

  For each source it reads the item `artifact` and finds:

    * the `artifact` itself, with its layout (`spring-boot`, `war`, `ear`
      or `plain`) and, if the JAR names them, its Maven coordinates (from
      `META-INF/maven/…/pom.properties`, or else from Spring Boot's
      `META-INF/build-info.properties` below the classpath root), main
      and start class, and the Spring Boot version that packaged it
    * a `library` for each JAR bundled in `BOOT-INF/lib/` or `WEB-INF/lib/`,
      and in an EAR for each module (a `.war`, `.jar` or `.rar` at its top
      level) and each JAR in `lib/`, with name and version from its
      `pom.properties`; libraries are not analyzed further (their code is
      described by their own maps, see the `sdmap` plugin)
    * a `package`, `class` and `method` for the artifact's own classes, with
      access flags, annotations, fields and, from generic signatures, the
      generic super class and interfaces, the generic types of fields
      (`generic_type`) and of method parameters and results
      (`generic_parameters`, `generic_returns`), each only where it says
      more than the erased type; and the `parameter_names` of a method,
      where its class file has them for every parameter (compiled with
      `-parameters`, or with debug information)
    * `calls` links between the artifact's own methods, including calls into
      lambda bodies, with the attribute `order`: the rank of the call among
      the caller's calls, by first occurrence in its bytecode, and
      `dispatch: true` where the call may reach an overriding method;
      `implements` links from each method to the nearest methods without
      code it implements (abstract methods, interface methods without a
      default) and `overrides` links to the nearest methods with code it
      overrides, each with `via` where a class implements an interface
      method with a method it inherits (see
      `SdmapJavaArchive.Hierarchy.overrides/1`); `references` links
      between its own classes; and `copies` links from an own class to
      another one that code copies its field values into (see
      `SdmapJavaArchive.Copies`), with the pairs of fields (`fields`: `from`,
      `to` and the converting method `via`, if any) and the methods that
      copy them (`methods`); getters and setters count where they are plain
      accessors (`property`), constructors where they store the parameter
      in a field
    * a `resource_file` for each file it ships besides its classes, such
      as a configuration file, a template or a page (`SdmapJar.Files`),
      which other analyzers read through the source
      (`SdmapJar.Connector.file_reader/1`)
    * its public API, as the technology `java` of the specification defines
      it: an `operation` for each `public` or `protected` method and
      constructor of a public class, with an `exposes` link from the
      method. The attribute `java` says whether it is `protected`,
      `static`, `deprecated` and, if the artifact has a module descriptor,
      `exported`. Every artifact gets its API, also an application; which
      contracts a map exposes, queries and outputs decide (see
      `SdmapSpec.Contract.exposed/2`)

  A call names a class, but the method may be declared in a super class or,
  as a default method, in a super interface: it is resolved as the JVM
  resolves it (see `SdmapJavaArchive.Hierarchy`), among the artifact's own
  classes. A virtual call of a method that an own class inherits from a
  library or the JDK (see `SdmapJavaArchive.Hierarchy.resolve/2`) leads to a
  `method` of that class with the attribute `inherited`, the types it may
  come from, and without access flags or code; the own methods that
  override or implement it link to it. A call is `dispatch: true` if the
  bytecode invokes it virtually (`invokevirtual`, `invokeinterface`, or a
  method reference of that kind) and the method it resolves to can be
  overridden (see
  `SdmapJavaArchive.Hierarchy.overridable?/2`). A call that resolves to
  several equally specific default methods, which javac never produces, is
  reported as a warning and gets no link. In the control flow, each call
  of a method, a method reference included, is `dispatch: true` where the
  `calls` link to that method is, and then names its `receiver`, the class
  the bytecode names, where that is not the method's class.

  A virtual call that names a type of a bundled library, which own classes
  extend or implement directly, leads to an inherited `method` of that
  type: the type is a `class` with only its `kind`, a child of its
  `library`, so that the own methods that implement the call link to it.
  If another `jar` source of the map holds the type as an own class with
  every such method, the links lead there and the type is left out.

  The `jar` sources of one map are joined after each was analyzed: calls
  that name a class of another source, methods inherited from one and
  methods that override or implement one of its methods are resolved over
  the classes of all sources (see `SdmapJar.Across`).

  Nested classes are named after their outer class's part of the name;
  the class body of an enum constant (`Op$1`) after the constant (`ADD`),
  as the enum's static initializer creates them.

  An EAR is an archive with `META-INF/application.xml` or with a `.war`
  at its top level and no classes of its own at `BOOT-INF/classes/` or
  `WEB-INF/classes/`. Its classes, if any, are not read: an EAR holds its
  code in its modules.

  Nested classes are children of their outer class. Problems with single
  entries, such as a malformed class file, are reported as warnings and the
  entry is skipped.

  ## Options

  `max_entries`, `max_entry_size`, `max_total_size` and `max_ratio` override
  the limits of `SdmapJavaArchive.Zip`.

  `control_flow` (boolean, default `true`): whether each method with code
  gets the attribute `control_flow`, its control flow as a graph (see
  `SdmapJavaArchive.ControlFlow`). It makes the map larger; `false` leaves
  it out.
  """

  @behaviour SdmapSdk.Analyzer

  alias SdmapJar.{Across, Files, Handed, Kept, Lambdas}
  alias SdmapJavaArchive.{Chains, ClassFile, Concurrent, Creation, Descriptor, Endings}
  alias SdmapJavaArchive.{Hierarchy, Implied, Objects, Properties, Reflection, Switches, Zip}
  alias SdmapSdk.{Analyzer.Contribution, Diagnostic, Element, Link, Parallel}
  alias SdmapSpec.Contract

  @limit_keys ~w(max_entries max_entry_size max_total_size max_ratio)

  @impl true
  def type, do: "jar"

  @impl true
  def sdk_version, do: "0.1.0"

  @impl true
  def requires, do: []

  @impl true
  def provides,
    do: [
      "artifact",
      "calls",
      "unit",
      "copies",
      "exposes:java",
      "implements",
      "library",
      "function",
      "operation:java",
      "overrides",
      "namespace",
      "references",
      "resource_file"
    ]

  @impl true
  def reads, do: []

  @doc "Applies if the snapshot has a source of type `jar`."
  @impl true
  def applies?(input), do: Enum.any?(input.sources, &(&1.type == "jar"))

  @impl true
  def validate_options(options) do
    errors =
      for {key, value} <- Enum.sort(options),
          error <- option_error(key, value),
          do: error

    if errors == [], do: :ok, else: {:error, errors}
  end

  defp option_error(key, value) when key in @limit_keys do
    if is_integer(value) and value > 0, do: [], else: [{"/" <> key, "must be a positive integer"}]
  end

  defp option_error("control_flow", value) do
    if is_boolean(value), do: [], else: [{"/control_flow", "must be true or false"}]
  end

  defp option_error(key, _value), do: [{"/" <> key, "is not an option of the jar analyzer"}]

  @impl true
  def analyze(input), do: analyze(input, max_concurrency: System.schedulers_online())

  @doc """
  Like `c:SdmapSdk.Analyzer.analyze/1`, with the number of class files parsed
  at the same time. The result does not depend on it.
  """
  @spec analyze(SdmapSdk.Analyzer.Input.t(), keyword()) :: {:ok, Contribution.t()}
  def analyze(input, opts) do
    limits =
      Map.merge(
        Zip.default_limits(),
        Map.new(Map.take(input.options, @limit_keys), fn {k, v} ->
          {String.to_existing_atom(k), v}
        end)
      )

    sources = Enum.filter(input.sources, &(&1.type == "jar"))

    opts =
      opts
      |> Keyword.put(:control_flow, Map.get(input.options, "control_flow", true))
      |> Keyword.put(:across, match?([_, _ | _], sources))

    results =
      SdmapSdk.Analyzer.map_nested(
        input,
        sources,
        "sources",
        & &1.id,
        fn source, input ->
          analyze_source(source, input.read, limits, Keyword.put(opts, :progress, input.progress))
        end
      )

    {elements, links} =
      external_in_sources(
        Enum.flat_map(results, & &1.elements),
        Enum.flat_map(results, & &1.links)
      )

    {elements, links} =
      case for(%{across: %{} = across} <- results, do: across) do
        [_, _ | _] = across -> Across.join(elements, links, across)
        _ -> {elements, links}
      end

    {:ok,
     %Contribution{
       elements: elements |> with_steps() |> with_containers(),
       links: links,
       diagnostics: Enum.flat_map(results, & &1.diagnostics)
     }}
  end

  # Adds to `steps` the chains and where a method creates an object, which
  # takes the methods of every source: a setter may be a class's of
  # another one.
  defp with_steps(elements) do
    by_key = for %Element{type: "function"} = e <- elements, into: %{}, do: {e.key, e.attributes}
    lookup = &by_key[&1]
    role = &Creation.Roles.role(&1, lookup)

    for e <- elements do
      with %Element{type: "function", attributes: %{"control_flow" => flow} = attributes} <- e,
           steps = Map.get(attributes, "steps", []),
           chains = Chains.of(flow, steps, "java", SdmapJar.Streams, lookup),
           [_ | _] = found <- chains ++ Creation.of(flow, steps, "java", role) do
        {steps, _none} = SdmapSdk.Steps.join(steps, found)
        %{e | attributes: Map.put(attributes, "steps", steps)}
      else
        _ -> e
      end
    end
  end

  defp with_containers(elements) do
    found = SdmapJavaArchive.Containers.by_artifact(elements, SdmapJar.Containers.table())

    for e <- elements do
      case found[e.id] do
        nil -> e
        containers -> %{e | attributes: Map.put(e.attributes, "containers", containers)}
      end
    end
  end

  # An external type of one source (a class in a library, see
  # external_element/4) that another source of the map holds as a class of
  # its own, with every method that calls name: the links lead to those
  # methods instead, and the external type is left out.
  defp external_in_sources(elements, links) do
    libraries = for %Element{type: "library", id: id} <- elements, into: MapSet.new(), do: id

    {external, own} =
      elements
      |> Enum.filter(&(&1.type == "unit"))
      |> Enum.split_with(&MapSet.member?(libraries, &1.parent))

    own =
      own
      |> Enum.sort_by(&{&1.key, &1.source})
      |> Enum.uniq_by(& &1.key)
      |> Map.new(&{&1.key, &1})

    methods = for %Element{type: "function"} = e <- elements, do: e
    by_id = Map.new(methods, &{&1.id, &1})

    moved =
      for class <- external,
          target = own[class.key],
          target != nil,
          stubs = Enum.filter(methods, &(&1.parent == class.id)),
          targets =
            Enum.map(stubs, fn m ->
              SdmapSpec.Id.element_id("function", target.source, m.key)
            end),
          Enum.all?(targets, &Map.has_key?(by_id, &1)),
          {from, to} <- [{class.id, target.id} | Enum.zip(Enum.map(stubs, & &1.id), targets)],
          into: %{},
          do: {from, to}

    move = &Map.get(moved, &1, &1)

    {Enum.reject(elements, &Map.has_key?(moved, &1.id)),
     links
     |> Enum.map(&%{&1 | from: move.(&1.from), to: move.(&1.to)})
     |> Enum.uniq()}
  end

  defp analyze_source(source, read, limits, opts) do
    loc = %{"source" => source.id, "item" => "artifact"}

    with {:ok, item} <- fetch_item(source),
         {:ok, bytes} <- read.(source.id, "artifact"),
         {:ok, entries, problems} <- zip_entries(bytes, limits, loc) do
      jar = %{
        source: source,
        item: item,
        bytes: bytes,
        entries: entries,
        loc: loc,
        limits: limits
      }

      warnings = Enum.map(problems, &entry_problem(&1, loc))
      result = build(jar, opts)
      %{result | diagnostics: warnings ++ result.diagnostics}
    else
      {:error, %Diagnostic{} = d} -> %{elements: [], links: [], diagnostics: [d]}
    end
  end

  defp fetch_item(source) do
    case Enum.find(source.items, &(&1.key == "artifact")) do
      nil ->
        {:error,
         Diagnostic.error(:missing_artifact, "the source has no item \"artifact\"", %{
           "source" => source.id
         })}

      item ->
        {:ok, item}
    end
  end

  defp zip_entries(bytes, limits, loc) do
    case Zip.entries(bytes, limits) do
      {:ok, entries, problems} ->
        {:ok, entries, problems}

      {:error, reason} ->
        {:error, Diagnostic.error(:invalid_jar, "cannot read the JAR: #{reason}", loc)}
    end
  end

  defp entry_problem({entry, reason}, loc),
    do:
      Diagnostic.warning(
        :skipped_entry,
        "skipped an entry: #{reason}",
        Map.put(loc, "entry", to_string(entry))
      )

  ## Building elements

  defp build(jar, opts) do
    layout = layout(jar.entries)
    {classes_prefix, lib_prefixes} = prefixes(layout)
    {coordinates, coord_warnings} = own_coordinates(jar, classes_prefix)
    {module, module_warnings} = module_info(jar, classes_prefix)
    manifest = manifest(jar)

    artifact =
      Element.new("artifact", jar.source.id, "artifact",
        name: artifact_name(jar.item, coordinates),
        attributes:
          compact(%{
            "sha256" => jar.item.sha256,
            "size" => jar.item.size,
            "layout" => layout,
            "purl" => coordinates[:purl],
            "group" => coordinates[:group],
            "artifact" => coordinates[:artifact],
            "version" => coordinates[:version],
            "main_class" => manifest["Main-Class"],
            "start_class" => manifest["Start-Class"],
            "spring_boot_version" => manifest["Spring-Boot-Version"],
            "module" => module && module.name
          })
      )

    lib_entries = library_entries(jar, lib_prefixes)
    class_entries = class_entries(jar, classes_prefix)
    report = progress(opts[:progress], length(lib_entries) + length(class_entries))
    {libraries, lib_warnings, bundled} = libraries(jar, lib_entries, artifact, report, opts)

    {classes, package_infos, class_warnings} =
      classes(jar, class_entries, opts, &report.(length(lib_entries) + &1))

    # Another source of the map may have more providers.
    services = if opts[:across], do: %{}, else: services(jar, classes_prefix, classes)

    {java_elements, links, call_warnings, resolved} =
      java(jar.source.id, artifact, {classes, services}, package_infos, bundled, jar.loc)

    {api_elements, api_links} =
      api(jar.source.id, artifact, classes, java_elements, api_namespace(coordinates), module)

    {resources, resource_warnings} =
      Files.resources(jar.bytes, jar.entries, classes_prefix, artifact, jar.loc)

    %{
      elements: [artifact | libraries] ++ java_elements ++ api_elements ++ resources,
      links: links ++ api_links,
      diagnostics:
        coord_warnings ++
          module_warnings ++
          lib_warnings ++ class_warnings ++ call_warnings ++ resource_warnings,
      across: if(opts[:across], do: across(jar.source.id, resolved))
    }
  end

  # What SdmapJar.Across reads of a source: its classes as the hierarchy
  # needs them, and the calls of each method that it could not resolve.
  defp across(source, {classes, resolved, gained}) do
    slim =
      for class <- classes do
        methods = Enum.map(class.methods, &Map.take(&1, [:name, :descriptor, :access]))

        class
        |> Map.take([:name, :kind, :access, :super, :interfaces])
        |> Map.put(:methods, methods)
      end

    open =
      for class <- classes,
          method <- class.methods,
          own = {class.name, method.name, method.descriptor},
          refs = shifted(open_calls(own, method, resolved), Map.get(gained, own, [])),
          refs != [],
          into: %{},
          do: {method_key(own), refs}

    %{id: source, classes: slim, open: open}
  end

  # The open calls with their places among the calls links of a caller
  # that gains calls (see SdmapJar.Handed), which stand before them.
  defp shifted(open, []), do: open

  defp shifted(open, gained) do
    for {ref, virtual?, before} <- open,
        do: {ref, virtual?, before + Enum.count(gained, fn {_, _, at} -> at <= before end)}
  end

  defp layout(entries) do
    cond do
      Enum.any?(entries, &String.starts_with?(&1.name, "BOOT-INF/classes/")) -> "spring-boot"
      Enum.any?(entries, &String.starts_with?(&1.name, "WEB-INF/classes/")) -> "war"
      Enum.any?(entries, &ear_entry?(&1.name)) -> "ear"
      true -> "plain"
    end
  end

  defp ear_entry?(name),
    do:
      name == "META-INF/application.xml" or
        (String.ends_with?(name, ".war") and not String.contains?(name, "/"))

  # The prefix of the artifact's own classes (nil: none are read) and the
  # folders of bundled archives, each with the extensions that count.
  defp prefixes("spring-boot"), do: {"BOOT-INF/classes/", [{"BOOT-INF/lib/", [".jar"]}]}
  defp prefixes("war"), do: {"WEB-INF/classes/", [{"WEB-INF/lib/", [".jar"]}]}
  defp prefixes("ear"), do: {nil, [{"", [".jar", ".war", ".rar"]}, {"lib/", [".jar"]}]}
  defp prefixes("plain"), do: {"", []}

  defp artifact_name(item, coordinates) do
    cond do
      coordinates[:artifact] -> "#{coordinates[:artifact]} #{coordinates[:version]}"
      Map.get(item, :origin) -> Path.basename(item.origin)
      true -> "artifact"
    end
  end

  defp manifest(jar) do
    case read_entry(jar.bytes, jar.entries, "META-INF/MANIFEST.MF") do
      {:ok, content} -> Properties.parse_manifest(content)
      _ -> %{}
    end
  end

  # The module descriptor of the artifact's own classes: `module-info.class`
  # at the root of its classes, or else, in a multi-release JAR, the one
  # for the highest Java version. A broken one is reported and left out.
  defp module_info(_jar, nil), do: {nil, []}

  defp module_info(jar, prefix) do
    versioned =
      for e <- jar.entries,
          [_, v] <- [Regex.run(~r"\AMETA-INF/versions/([0-9]{1,4})/module-info\.class\z", e.name)],
          do: {String.to_integer(v), e.name}

    candidates =
      [prefix <> "module-info.class" | versioned |> Enum.sort(:desc) |> Enum.map(&elem(&1, 1))]

    case Enum.find(candidates, fn name -> Enum.any?(jar.entries, &(&1.name == name)) end) do
      nil ->
        {nil, []}

      name ->
        with {:ok, bytes} <- read_entry(jar.bytes, jar.entries, name),
             {:ok, %{module: %{} = module}} <- ClassFile.parse(bytes) do
          {module, []}
        else
          {:ok, _class} -> {nil, [entry_problem({name, :not_a_module_descriptor}, jar.loc)]}
          {:error, reason} -> {nil, [entry_problem({name, reason}, jar.loc)]}
        end
    end
  end

  # The artifact's own Maven coordinates, from the pom.properties at the top
  # of the JAR, if there is exactly one, or else from the build information
  # that Spring Boot's Maven and Gradle plugins write (`build.group`,
  # `build.artifact`, `build.version`), which Gradle builds without a
  # pom.properties often have.
  defp own_coordinates(jar, classes_prefix) do
    poms = for e <- jar.entries, pom_properties?(e.name), do: e

    case poms do
      [pom] ->
        case read_entry(jar.bytes, jar.entries, pom.name) do
          {:ok, content} -> {coordinates(Properties.parse_properties(content)), []}
          {:error, reason} -> {%{}, [entry_problem({pom.name, reason}, jar.loc)]}
        end

      _ ->
        build_info(jar, classes_prefix)
    end
  end

  defp build_info(_jar, nil), do: {%{}, []}

  defp build_info(jar, classes_prefix) do
    name = classes_prefix <> "META-INF/build-info.properties"

    case read_entry(jar.bytes, jar.entries, name) do
      {:ok, content} ->
        props = Properties.parse_properties(content)

        {coordinates(%{
           "groupId" => props["build.group"],
           "artifactId" => props["build.artifact"],
           "version" => props["build.version"]
         }), []}

      {:error, :missing} ->
        {%{}, []}

      {:error, reason} ->
        {%{}, [entry_problem({name, reason}, jar.loc)]}
    end
  end

  defp pom_properties?(name),
    do: Regex.match?(~r{\AMETA-INF/maven/[^/]+/[^/]+/pom\.properties\z}, name)

  defp coordinates(%{"groupId" => g, "artifactId" => a, "version" => v})
       when is_binary(g) and is_binary(a) and is_binary(v) and g != "" and a != "" and v != "",
       do: %{group: g, artifact: a, version: v, purl: "pkg:maven/#{g}/#{a}@#{v}"}

  defp coordinates(_props), do: %{}

  defp compact(map), do: map |> Enum.reject(fn {_, v} -> is_nil(v) end) |> Map.new()

  # The providers that `META-INF/services` names for interfaces of the
  # artifact: the lines of a file without their comments.
  defp services(jar, prefix, classes) do
    for %{name: interface, kind: "interface"} <- classes,
        {:ok, bytes} <- [
          read_entry(jar.bytes, jar.entries, prefix <> "META-INF/services/" <> interface)
        ],
        String.valid?(bytes),
        into: %{} do
      lines = for line <- String.split(bytes, ["\r", "\n"]), do: line |> String.split("#") |> hd()
      {interface, for(line <- lines, name = String.trim(line), name != "", uniq: true, do: name)}
    end
  end

  defp read_entry(bytes, entries, name) do
    case Enum.find(entries, &(&1.name == name)) do
      nil -> {:error, :missing}
      entry -> Zip.read(bytes, entry)
    end
  end

  ## Libraries

  # Reports `done` of `total` classes and libraries of a source to its
  # progress function, about a hundred times at most.
  defp progress(nil, _total), do: fn _done -> :ok end
  defp progress(_fun, 0), do: fn _done -> :ok end

  defp progress(fun, total) do
    step = max(div(total, 100), 1)

    fn done ->
      if rem(done, step) == 0 or done == total,
        do: fun.(done, total, "classes and libraries"),
        else: :ok
    end
  end

  defp library_entries(jar, prefixes) do
    for e <- jar.entries,
        Enum.any?(prefixes, fn {prefix, extensions} ->
          String.starts_with?(e.name, prefix) and
            not String.contains?(String.replace_prefix(e.name, prefix, ""), "/") and
            String.ends_with?(e.name, extensions)
        end),
        do: e
  end

  defp libraries(jar, jars, artifact, report, opts) do
    {found, warnings} =
      jars
      |> Parallel.stream(&library(jar, &1), Keyword.take(opts, [:max_concurrency]))
      |> Enum.with_index(1)
      |> Enum.map(fn {result, done} ->
        report.(done)
        result
      end)
      |> Enum.unzip()

    # Two bundled JARs with the same coordinates keep their paths as keys.
    dup_purls =
      found
      |> Enum.map(& &1.attrs["purl"])
      |> Enum.reject(&is_nil/1)
      |> Enum.frequencies()
      |> Enum.filter(fn {_, n} -> n > 1 end)
      |> MapSet.new(&elem(&1, 0))

    elements =
      for lib <- found do
        purl = lib.attrs["purl"]
        key = if purl && not MapSet.member?(dup_purls, purl), do: purl, else: "path:" <> lib.path

        {Element.new("library", jar.source.id, key,
           name: lib.name,
           parent: artifact.id,
           layers: ["libraries"],
           attributes: lib.attrs
         ), Map.get(lib, :classes, [])}
      end

    # The library of each class that a library holds; the first by key.
    bundled =
      for {lib, classes} <- Enum.sort_by(elements, &elem(&1, 0).key, :desc),
          class <- classes,
          into: %{},
          do: {class, lib.id}

    {Enum.map(elements, &elem(&1, 0)), List.flatten(warnings), bundled}
  end

  # The names of the classes in a library, without module descriptors and
  # versioned or other entries under META-INF.
  defp library_classes(entries) do
    for %{name: name} <- entries,
        String.ends_with?(name, ".class"),
        not String.starts_with?(name, "META-INF/"),
        Path.basename(name) not in ["module-info.class", "package-info.class"],
        do: name |> String.replace_suffix(".class", "") |> String.replace("/", ".")
  end

  defp library(jar, entry) do
    file = Path.basename(entry.name)
    base = %{path: entry.name, name: file, attrs: %{"path" => entry.name, "size" => entry.size}}

    with {:ok, bytes} <- Zip.read(jar.bytes, entry),
         base = put_in(base.attrs["sha256"], SdmapSpec.Id.digest(bytes)),
         {:ok, entries, _problems} <- Zip.entries(bytes, jar.limits) do
      coords = library_coordinates(bytes, entries, file)

      lib =
        if coords == %{},
          do: base,
          else: %{
            base
            | name: "#{coords.artifact} #{coords.version}",
              attrs:
                Map.merge(base.attrs, %{
                  "purl" => coords.purl,
                  "group" => coords.group,
                  "artifact" => coords.artifact,
                  "version" => coords.version
                })
          }

      {Map.put(lib, :classes, library_classes(entries)), []}
    else
      {:error, reason} -> {base, [entry_problem({entry.name, reason}, jar.loc)]}
    end
  end

  # A library may contain several pom.properties (for example when it is
  # shaded). Take the only one, or the one matching the file name.
  defp library_coordinates(bytes, entries, file) do
    candidates =
      for e <- entries,
          String.starts_with?(e.name, "META-INF/maven/"),
          String.ends_with?(e.name, "/pom.properties"),
          {:ok, content} <- [Zip.read(bytes, e)],
          coords = coordinates(Properties.parse_properties(content)),
          coords != %{},
          do: coords

    case candidates do
      [one] -> one
      many -> Enum.find(many, %{}, &(file == "#{&1.artifact}-#{&1.version}.jar"))
    end
  end

  ## Classes

  defp class_entries(_jar, nil), do: []

  defp class_entries(jar, prefix) do
    for e <- jar.entries,
        String.starts_with?(e.name, prefix),
        rest = String.replace_prefix(e.name, prefix, ""),
        String.ends_with?(rest, ".class"),
        not String.starts_with?(rest, "META-INF/"),
        prefix != "" or not library_dir?(rest),
        Path.basename(rest) != "module-info.class",
        do: {e, rest}
  end

  defp classes(jar, class_entries, opts, report) do
    parsed =
      class_entries
      |> Parallel.stream(
        fn {e, rest} -> {e, rest, parse_class(jar.bytes, e, opts[:control_flow])} end,
        Keyword.take(opts, [:max_concurrency])
      )
      |> Enum.with_index(1)
      |> Enum.map(fn {result, done} ->
        report.(done)
        result
      end)

    {ok, warnings} =
      Enum.reduce(parsed, {[], []}, fn
        {e, rest, {:ok, class}}, {ok, warnings} ->
          expected = rest |> String.replace_suffix(".class", "") |> String.replace("/", ".")

          if class.name == expected,
            do: {[class | ok], warnings},
            else:
              {ok, [entry_problem({e.name, :class_name_does_not_match_path}, jar.loc) | warnings]}

        {e, _rest, {:error, reason}}, {ok, warnings} ->
          d =
            Diagnostic.warning(
              :invalid_class_file,
              "skipped a class file: #{reason}",
              Map.put(jar.loc, "entry", e.name)
            )

          {ok, [d | warnings]}
      end)

    {package_infos, classes} = Enum.split_with(ok, &String.ends_with?(&1.name, ".package-info"))

    {Enum.sort_by(classes, & &1.name), Map.new(package_infos, &{package_of(&1.name), &1}),
     Enum.reverse(warnings)}
  end

  defp library_dir?(rest), do: String.starts_with?(rest, ["BOOT-INF/", "WEB-INF/"])

  defp parse_class(bytes, entry, control_flow?) do
    with {:ok, content} <- Zip.read(bytes, entry),
         do: ClassFile.parse(content, control_flow: control_flow?, copies: true)
  end

  defp package_of(class_name) do
    case String.split(class_name, ".") |> Enum.drop(-1) do
      [] -> ""
      parts -> Enum.join(parts, ".")
    end
  end

  ## Java elements and links

  defp java(source, artifact, {classes, services}, package_infos, bundled, loc) do
    by_name = Map.new(classes, &{&1.name, &1})
    hierarchy = Hierarchy.new(classes, Map.keys(bundled))

    packages =
      classes
      |> Enum.map(&package_of(&1.name))
      |> Enum.uniq()
      |> Map.new(fn pkg ->
        info = package_infos[pkg]

        {pkg,
         Element.new("namespace", source, package_key(pkg),
           parent: artifact.id,
           layers: ["java"],
           attributes: if(info, do: %{"annotations" => info.annotations}, else: %{})
         )}
      end)

    constants = enum_constants(classes)
    {classes, resolved, method_calls, hierarchy} = resolve_calls(classes, hierarchy, services)

    class_elements =
      Map.new(classes, &{&1.name, class_element(source, &1, by_name, packages, constants)})

    class_elements =
      Map.merge(class_elements, external_elements(source, resolved, hierarchy, bundled))

    chains = chains(classes, hierarchy)

    overriding = Hierarchy.overrides(hierarchy)
    code = {resolved, method_calls, hierarchy, Lambdas.read(classes, hierarchy, overriding)}

    {own_methods, gained, only_kept, never} =
      own_methods(source, classes, code, class_elements, chains)

    inherited_methods =
      for {_ref, {:ok, {class, name, descriptor} = target}} <- resolved,
          types = Hierarchy.inherited(hierarchy, target),
          types != nil,
          into: %{} do
        method = %{name: name, descriptor: descriptor}
        {target, inherited_element(source, %{name: class}, method, types, class_elements)}
      end

    method_elements = Map.merge(inherited_methods, own_methods)

    # Ranked by first occurrence in the caller's code: `order` is 0, 1, 2,
    # … over the caller's calls links.
    calls =
      for class <- classes,
          method <- class.methods,
          own = {class.name, method.name, method.descriptor},
          from = method_elements[own],
          {{target, attributes}, rank} <-
            method_calls[own] |> ranked(Map.get(gained, own, []), only_kept[own], never[own]),
          to = method_elements[target],
          to != nil,
          do: Link.new("calls", from.id, to.id, Map.put(attributes, "order", rank))

    warnings =
      for {ref, {:ambiguous, candidates}} <- Enum.sort(resolved),
          do: ambiguous_call(ref, candidates, loc)

    cut =
      for class <- classes,
          %{control_flow: %{"truncated" => true} = flow} = method <- class.methods,
          do: truncated_flow(class, method, length(flow["nodes"]), loc)

    overrides =
      for {from, to, via, kind} <- overriding,
          from_element = method_elements[from],
          to_element = method_elements[to],
          from_element != nil and to_element != nil,
          do: Link.new(Atom.to_string(kind), from_element.id, to_element.id, via_attributes(via))

    lambdas = lambda_links(classes, hierarchy, method_elements, overrides, never)

    references =
      for class <- classes,
          ref <- class.references,
          target = class_elements[ref],
          target != nil,
          do: Link.new("references", class_elements[class.name].id, target.id)

    copies = copies_links(classes, hierarchy, class_elements)

    elements = Map.values(packages) ++ Map.values(class_elements) ++ Map.values(method_elements)

    {elements, Enum.uniq(calls ++ overrides ++ lambdas ++ references ++ copies), warnings ++ cut,
     {classes, resolved, gained}}
  end

  # The elements of the methods with code, their control flows resolved,
  # the calls that methods gain (see SdmapJar.Handed) beyond their own, and
  # the lambdas that they only keep, and that never run (see
  # SdmapJar.Lambdas).
  defp own_methods(source, classes, code, class_elements, chains) do
    {resolved, method_calls, hierarchy, lambdas} = code
    kept = Kept.read(classes, hierarchy)
    concurrent = Concurrent.read(classes, hierarchy)

    for class <- classes, method <- class.methods, reduce: {%{}, %{}, %{}, %{}} do
      {elements, gained, only_kept, never} ->
        own = {class.name, method.name, method.descriptor}
        calls = for {{target, _dispatch?}, _rank} <- method_calls[own], do: target

        {flow, only, dead} =
          method.control_flow
          |> resolve_flow(resolved, method_calls[own])
          |> Lambdas.flow(method.lambdas, lambdas)

        {flow, new} =
          flow
          |> without_helpers()
          |> Handed.flow(own, Enum.map(calls, &method_key/1), hierarchy, kept)

        method = %{method | control_flow: Concurrent.mark(flow, concurrent)}
        element = method_element(source, class, method, class_elements, chains)
        new = Enum.reject(new, &(elem(&1, 0) in calls))

        {Map.put(elements, own, element),
         if(new == [], do: gained, else: Map.put(gained, own, new)),
         Map.put(only_kept, own, only), Map.put(never, own, dead)}
    end
  end

  # The calls of a method with those it gains (see SdmapJar.Handed), each
  # before the call of its own that follows it in the code, with the
  # attributes of its link, without the lambdas that never run.
  defp ranked(calls, gained, only_kept, never) do
    own =
      for {{target, dispatch?}, rank} <- calls, method_key(target) not in never do
        handed = if method_key(target) in only_kept, do: %{"handed" => true}, else: %{}
        {{rank, 1}, {target, Map.merge(handed, dispatch(dispatch?))}}
      end

    new =
      for {target, how, before} <- gained do
        handed = if how == :called, do: %{}, else: %{"handed" => true}
        {{before, 0}, {target, Map.merge(handed, dispatch(how == :dispatched))}}
      end

    (new ++ own) |> Enum.sort_by(&elem(&1, 0)) |> Enum.map(&elem(&1, 1)) |> Enum.with_index()
  end

  defp dispatch(true), do: %{"dispatch" => true}
  defp dispatch(false), do: %{}

  # A `copies` link from each own class to each other own class that code
  # copies field values into (see `SdmapJavaArchive.Copies`), with the pairs
  # of fields and the methods that copy them. A getter or setter counts
  # only if it is a plain accessor (`property`), a constructor argument only
  # if the constructor stores the parameter in a field as it is.
  defp copies_links(classes, hierarchy, class_elements) do
    by_name = Map.new(classes, &{&1.name, &1})

    methods =
      for class <- classes, method <- class.methods, into: %{} do
        {{class.name, method.name, method.descriptor}, method}
      end

    known = %{hierarchy: hierarchy, by_name: by_name, methods: methods}

    for class <- classes,
        method <- class.methods,
        copy <- method.copies,
        {:ok, {from_class, from_field}} <- [copy_end(copy.from, :read, known)],
        {:ok, {to_class, to_field}} <- [copy_end(copy.to, :write, known)],
        from_class != to_class,
        from = class_elements[from_class],
        to = class_elements[to_class],
        from != nil and to != nil do
      {{from.id, to.id}, field_pair(from_field, to_field, copy.via),
       method_key({class.name, method.name, method.descriptor})}
    end
    |> Enum.group_by(&elem(&1, 0), &Tuple.delete_at(&1, 0))
    |> Enum.sort()
    |> Enum.map(fn {{from, to}, entries} ->
      fields = entries |> Enum.map(&elem(&1, 0)) |> Enum.uniq() |> Enum.sort_by(&pair_key/1)
      methods = entries |> Enum.map(&elem(&1, 1)) |> Enum.uniq() |> Enum.sort()
      Link.new("copies", from, to, %{"fields" => fields, "methods" => methods})
    end)
  end

  # The class and field at one end of a copy.
  defp copy_end({:call, ref}, access, known) do
    with {:ok, {class, _, _} = target} <- Hierarchy.resolve(known.hierarchy, ref),
         %{property: {^access, field}} <- known.methods[target],
         do: {:ok, {class, field}},
         else: (_ -> :error)
  end

  defp copy_end({:field, {class, name, _descriptor}}, _access, known),
    do: field_owner(known.by_name, class, name, 0)

  defp copy_end({:argument, constructor, index}, :write, known) do
    with {class, _, _} <- constructor,
         %{parameter_fields: fields} <- known.methods[constructor],
         {^index, field} <- List.keyfind(fields, index, 0),
         do: {:ok, {class, field}},
         else: (_ -> :error)
  end

  # The own class that declares a field, from the class the bytecode names
  # up through its super classes.
  defp field_owner(_by_name, _class, _name, depth) when depth > 64, do: :error

  defp field_owner(by_name, class, name, depth) do
    case by_name[class] do
      nil ->
        :error

      c ->
        if Enum.any?(c.fields, &(&1.name == name and "static" not in &1.access)),
          do: {:ok, {class, name}},
          else: field_owner(by_name, c.super, name, depth + 1)
    end
  end

  @boxes ~w(Boolean Byte Character Short Integer Long Float Double)
         |> Enum.map(&("java.lang." <> &1))

  defp field_pair(from, to, via) do
    pair = %{"from" => from, "to" => to}

    case via do
      nil ->
        pair

      {class, name, _} = call ->
        if boxing?(class, name), do: pair, else: Map.put(pair, "via", method_key(call))
    end
  end

  # Boxing and unboxing, which javac adds where a primitive meets its box.
  defp boxing?(class, name),
    do: class in @boxes and (name == "valueOf" or String.ends_with?(name, "Value"))

  defp pair_key(pair), do: {pair["from"], pair["to"], pair["via"] || ""}

  # An `implements` link with `lambda: true` from the method that each
  # lambda or method reference calls to the interface method it
  # implements, where both are in the map (the interface method also as an
  # inherited one) and no overriding link joins them already.
  defp lambda_links(classes, hierarchy, method_elements, overrides, never) do
    linked = MapSet.new(overrides, &{&1.from, &1.to})

    for class <- classes,
        method <- class.methods,
        {target, interface_method} <- method.lambdas,
        {:ok, from} <- [Hierarchy.resolve(hierarchy, target)],
        method_key(from) not in never[{class.name, method.name, method.descriptor}],
        {:ok, to} <- [Hierarchy.resolve(hierarchy, interface_method)],
        from_element = method_elements[from],
        to_element = method_elements[to],
        from_element != nil and to_element != nil and from != to,
        not MapSet.member?(linked, {from_element.id, to_element.id}),
        uniq: true,
        do: Link.new("implements", from_element.id, to_element.id, %{"lambda" => true})
  end

  ## Public API

  # The `java` contracts of the artifact's public API (see the technology
  # `java`): an operation for each public or protected method or
  # constructor of a public class, which the method exposes.
  defp api(source, artifact, classes, java_elements, namespace, module) do
    by_name = Map.new(classes, &{&1.name, &1})
    methods = for %Element{type: "function"} = e <- java_elements, into: %{}, do: {e.key, e}
    exported = exported_packages(module)

    classes
    |> Enum.filter(&api_class?(&1, by_name))
    |> Enum.flat_map(fn class ->
      for method <- class.methods,
          api_method?(class, method),
          element = methods[method_key({class.name, method.name, method.descriptor})],
          element != nil do
        op = api_operation(source, artifact, class, method, element, namespace, exported)
        {op, Link.new("exposes", element.id, op.id)}
      end
    end)
    |> Enum.unzip()
  end

  defp api_operation(source, artifact, class, method, element, namespace, exported) do
    address = Contract.java_address(class.name, method.name, method.descriptor)

    Element.new("operation", source, Contract.key("java", namespace, address),
      name: api_name(class.name, method.name, element.name),
      parent: artifact.id,
      layers: ["java"],
      attributes: %{
        "contract" => Contract.attribute("call", "java", namespace, address),
        "java" =>
          compact(%{
            "class" => class.name,
            "method" => method.name,
            "descriptor" => method.descriptor,
            "access" => if("public" in method.access, do: "public", else: "protected"),
            "static" => if("static" in method.access, do: true),
            "deprecated" => if(deprecated?(class) or deprecated?(method), do: true),
            "exported" => exported && MapSet.member?(exported, package_of(class.name))
          })
      }
    )
  end

  # The packages a module exports to all modules; nil without a module.
  defp exported_packages(nil), do: nil

  defp exported_packages(module),
    do: for(%{package: p, to: []} <- module.exports, into: MapSet.new(), do: p)

  # A public class, nested (if at all) only in public classes of the
  # artifact.
  defp api_class?(class, by_name) do
    class.kind != "module" and "public" in class.access and "synthetic" not in class.access and
      case outer_class(class.name, by_name) do
        nil -> true
        outer -> api_class?(by_name[outer], by_name)
      end
  end

  # Public, or protected outside a final class; neither synthetic nor a
  # bridge; no static initializer.
  defp api_method?(class, method) do
    method.name != "<clinit>" and
      ("public" in method.access or
         ("protected" in method.access and "final" not in class.access)) and
      "synthetic" not in method.access and "bridge" not in method.access
  end

  defp deprecated?(member),
    do: Enum.any?(member.annotations, &(&1["type"] == "java.lang.Deprecated"))

  # `Owner.find(String)`, and `new Owner(String)` for a constructor, with
  # the parameters of the method element's name.
  defp api_name(class, method, element_name) do
    simple = class |> String.split(".") |> List.last() |> String.replace("$", ".")
    params = element_name |> String.split("(", parts: 2) |> List.last()

    if method == "<init>",
      do: "new #{simple}(#{params}",
      else: "#{simple}.#{method}(#{params}"
  end

  # The namespace of the artifact's API: its Maven coordinates without
  # version, if it names them.
  defp api_namespace(%{group: g, artifact: a}), do: "#{g}:#{a}"
  defp api_namespace(_coordinates), do: nil

  # The classes, their control flows followed through exceptions (see
  # SdmapJavaArchive.Endings), what each call resolves to, the calls of
  # each method (see method_calls/4), by method, and the hierarchy with the inherited
  # methods that calls name (see SdmapJavaArchive.Hierarchy.inherit/2).
  # Only a virtual call can reach a method of a library type that the
  # artifact overrides; any other call of one stays unresolved. An
  # inherited method then resolves to itself.
  defp resolve_calls(classes, hierarchy, services) do
    invocations =
      for class <- classes,
          method <- class.methods,
          invocation <- method.invocations,
          do: invocation

    virtual =
      for {ref, kind} <- invocations, kind in [:virtual, :interface], into: MapSet.new(), do: ref

    results =
      for {ref, _kind} <- invocations, uniq: true, do: {ref, Hierarchy.resolve(hierarchy, ref)}

    inherited = for {ref, {:inherited, ref}} <- results, ref in virtual, do: ref

    resolved =
      Map.new(results, fn
        {ref, {:inherited, ref}} -> {ref, if(ref in virtual, do: {:ok, ref}, else: :unresolved)}
        result -> result
      end)

    hierarchy = Hierarchy.inherit(hierarchy, inherited)

    classes =
      classes
      |> Switches.name()
      |> Endings.apply(resolved, hierarchy)
      |> Reflection.resolve(services)
      |> Objects.mark()
      |> Implied.mark(resolved, hierarchy)

    method_calls =
      for class <- classes, method <- class.methods, into: %{} do
        {{class.name, method.name, method.descriptor},
         class.name
         |> method_calls(method, resolved, hierarchy)
         |> without_replaced(method.control_flow, resolved)}
      end

    {classes, resolved, method_calls, hierarchy}
  end

  # The calls without those that a proxy takes (see
  # `SdmapJavaArchive.Reflection`), unless another node still makes them.
  defp without_replaced(calls, %{"replaced" => keys, "truncated" => false} = flow, resolved) do
    left = for %{"method" => key} <- flow["nodes"], do: resolved_key(key, resolved)
    gone = Enum.map(keys, &resolved_key(&1, resolved)) -- left
    Enum.reject(calls, fn {{target, _dispatch?}, _rank} -> method_key(target) in gone end)
  end

  defp without_replaced(calls, _flow, _resolved), do: calls

  # The methods a method calls, resolved, each with whether the call may be
  # dispatched to an overriding method, in the order of first occurrence.
  defp method_calls(class, method, resolved, hierarchy) do
    self = {class, method.name, method.descriptor}

    calls =
      for {ref, kind} <- method.invocations,
          {:ok, target} <- [resolved[ref]],
          target != self,
          do: {target, kind in [:virtual, :interface]}

    calls
    |> Enum.map(&elem(&1, 0))
    |> Enum.uniq()
    |> Enum.map(fn target ->
      virtual? = Enum.any?(calls, fn {t, v} -> t == target and v end)
      {target, virtual? and Hierarchy.overridable?(hierarchy, target)}
    end)
    |> Enum.with_index()
  end

  # The calls of a method that stay unresolved, in the order of first
  # occurrence: each with whether a call of it is virtual and the number of
  # resolved calls before it, its place among the caller's calls links (see
  # SdmapJar.Across).
  defp open_calls(self, method, resolved) do
    {open, _resolved} =
      Enum.reduce(method.invocations, {[], MapSet.new()}, fn {ref, kind}, {open, seen} ->
        case resolved[ref] do
          {:ok, target} when target != self ->
            {open, MapSet.put(seen, target)}

          :unresolved ->
            {[{ref, kind in [:virtual, :interface], MapSet.size(seen)} | open], seen}

          _ ->
            {open, seen}
        end
      end)

    virtual = for {ref, true, _before} <- open, into: MapSet.new(), do: ref

    for {ref, _virtual?, before} <- open |> Enum.reverse() |> Enum.uniq_by(&elem(&1, 0)),
        do: {ref, MapSet.member?(virtual, ref), before}
  end

  # The control flow with each call naming the method it resolves to, as
  # its calls link does, and `dispatch: true` where that link has it: also
  # for a method reference, which stands for a call of the method it
  # names. A lambda body is never overridable, so it never has it.
  defp resolve_flow(%{"nodes" => nodes} = flow, resolved, calls) do
    dispatched = for {{target, true}, _rank} <- calls, into: MapSet.new(), do: method_key(target)
    %{flow | "nodes" => Enum.map(nodes, &resolve_node(&1, resolved, dispatched))}
  end

  defp resolve_flow(flow, _resolved, _calls), do: flow

  # They are for `SdmapJar.Kept` and `SdmapJavaArchive.Endings` only: the
  # map does not have them.
  defp without_helpers(nil), do: nil
  defp without_helpers(flow), do: Map.drop(flow, ["replaced", "static_writes", "thrown"])

  defp resolve_node(%{"kind" => "call", "method" => key} = node, resolved, dispatched) do
    target = resolved_key(key, resolved)
    node = Map.put(node, "method", target)

    if MapSet.member?(dispatched, target),
      do: Map.put(node, "dispatch", true) |> receiver(key, target),
      else: node
  end

  defp resolve_node(node, _resolved, _dispatched), do: node

  defp resolved_key(key, resolved) do
    with [class, rest] <- String.split(key, "#", parts: 2),
         [name, args] <- String.split(rest, "(", parts: 2),
         {:ok, target} <- Map.get(resolved, {class, name, "(" <> args}) do
      method_key(target)
    else
      _ -> key
    end
  end

  # A dispatched call names the class of the object it is made on, its
  # `receiver`, where that is not the class of the method it resolves to:
  # only methods of that class or below can run.
  defp receiver(node, key, target) do
    case {String.split(key, "#", parts: 2), String.split(target, "#", parts: 2)} do
      {[named, _], [resolved, _]} when named != resolved -> Map.put(node, "receiver", named)
      _ -> node
    end
  end

  defp method_key({class, name, descriptor}), do: "#{class}##{name}#{descriptor}"

  defp via_attributes([]), do: %{}
  defp via_attributes(classes), do: %{"via" => classes}

  defp ambiguous_call({class, name, descriptor}, candidates, loc) do
    Diagnostic.warning(
      :ambiguous_call,
      "a call of #{class}##{name}#{descriptor} resolves to several default methods: " <>
        Enum.map_join(candidates, ", ", fn {c, _, _} -> c end),
      Map.put(loc, "method", "#{class}##{name}#{descriptor}")
    )
  end

  defp truncated_flow(class, method, count, loc) do
    key = method_key({class.name, method.name, method.descriptor})

    Diagnostic.warning(
      :truncated_control_flow,
      "#{key} has too many steps: its control flow has only the first #{count}",
      Map.put(loc, "method", key)
    )
  end

  defp package_key(""), do: "(default package)"
  defp package_key(pkg), do: pkg

  defp class_element(source, class, by_name, packages, constants) do
    {parent, name} =
      case outer_class(class.name, by_name) do
        nil ->
          {packages[package_of(class.name)].id, class.name |> String.split(".") |> List.last()}

        outer ->
          {SdmapSpec.Id.element_id("unit", source, outer),
           constants[class.name] || String.replace_prefix(class.name, outer <> "$", "")}
      end

    Element.new("unit", source, class.name,
      name: name,
      parent: parent,
      layers: ["java"],
      attributes:
        compact(%{
          "kind" => class.kind,
          "access" => class.access,
          "super" => class.super,
          "interfaces" => class.interfaces,
          "type_parameters" => type_parameters(class),
          "generic_super" => generic_super(class),
          "generic_interfaces" => generic_interfaces(class),
          "annotations" => class.annotations,
          "source_file" => class.source_file,
          "major_version" => class.major_version,
          "fields" => Enum.map(class.fields, &field_json/1)
        })
    )
  end

  defp type_parameters(%{signature: %{type_parameters: [_ | _] = names}}), do: names
  defp type_parameters(_class), do: nil

  # The generic forms, only where they say more than the erased ones.
  defp generic_super(%{signature: %{super: super}, super: erased}) when super != erased,
    do: super

  defp generic_super(_class), do: nil

  defp generic_interfaces(%{signature: %{interfaces: generic}, interfaces: erased})
       when generic != erased,
       do: generic

  defp generic_interfaces(_class), do: nil

  # The longest prefix before a `$` that names another class of the artifact.
  defp outer_class(name, by_name) do
    parts = String.split(name, "$")

    (length(parts) - 1)..1//-1
    |> Enum.map(&Enum.join(Enum.take(parts, &1), "$"))
    |> Enum.find(&Map.has_key?(by_name, &1))
  end

  defp field_json(field) do
    type =
      case Descriptor.field(field.descriptor) do
        {:ok, type} -> type
        :error -> field.descriptor
      end

    compact(%{
      "name" => field.name,
      "type" => type,
      "generic_type" => if(field.signature != type, do: field.signature),
      "access" => field.access,
      "annotations" => field.annotations,
      "objects" => field[:objects]
    })
  end

  # The enum constant that each class body of an enum constant stands for
  # (javac names it like `Op$1`): the static initializer creates the
  # constants in the order the enum declares them, each as its enum or as
  # its class body. Without a control flow, or if the two do not match up,
  # none.
  defp enum_constants(classes) do
    for %{kind: "enum", name: enum} = class <- classes,
        init = Enum.find(class.methods, &(&1.name == "<clinit>")),
        %{"nodes" => nodes} <- [init && init.control_flow],
        names = for(f <- class.fields, "enum" in f.access, do: f.name),
        created =
          nodes
          |> Enum.filter(&(&1["kind"] == "create" and enum_body?(&1["class"], enum)))
          |> Enum.take(length(names)),
        length(created) == length(names),
        {%{"class" => body}, name} <- Enum.zip(created, names),
        body != enum,
        into: %{},
        do: {body, name}
  end

  defp enum_body?(class, enum),
    do: class == enum or Regex.match?(~r/\A\$[0-9]+\z/, String.replace_prefix(class, enum, ""))

  # The external types that calls name, in the library that holds them.
  defp external_elements(source, resolved, hierarchy, bundled) do
    external = Hierarchy.external(hierarchy)

    for {_ref, {:ok, {class, _, _}}} <- resolved,
        kind = external[class],
        kind != nil,
        into: %{},
        do: {class, external_element(source, class, kind, bundled[class])}
  end

  # A type of a bundled library that classes of the artifact extend or
  # implement and that calls name (see SdmapJavaArchive.Hierarchy.new/2):
  # only its name and kind, in the library; its methods are inherited ones.
  defp external_element(source, class, kind, library) do
    Element.new("unit", source, class,
      name: class |> String.split(".") |> List.last(),
      parent: library,
      layers: ["java"],
      attributes: %{"kind" => kind}
    )
  end

  defp method_element(source, class, method, class_elements, chains) do
    {params, returns} = signature(method.descriptor)

    Element.new("function", source, "#{class.name}##{method.name}#{method.descriptor}",
      name: method_name(class.name, method.name, params),
      parent: class_elements[class.name].id,
      layers: ["java"],
      attributes:
        compact(%{
          "kind" => function_kind(method.name),
          "descriptor" => method.descriptor,
          "parameters" => params,
          "returns" => returns,
          "generic_parameters" => generic_parameters(method.signature, params),
          "generic_returns" => generic_returns(method.signature, returns),
          "parameter_names" => method.parameter_names,
          "access" => method.access,
          "annotations" => method.annotations,
          "parameter_annotations" =>
            if(Enum.all?(method.parameter_annotations, &(&1 == [])),
              do: nil,
              else: method.parameter_annotations
            ),
          "property" => property(method.property),
          "fluent" => fluent(method, chains),
          "stores" => stores(method),
          "control_flow" => method.control_flow,
          "steps" => steps(method.control_flow)
        })
    )
  end

  # A method that a class inherits from a library type and that a call
  # names (see SdmapJavaArchive.Hierarchy.inherit/2): no access flags or
  # code, since the library is not in the map, but the types it may come
  # from.
  defp inherited_element(source, class, method, types, class_elements) do
    {params, returns} = signature(method.descriptor)

    Element.new("function", source, "#{class.name}##{method.name}#{method.descriptor}",
      name: method_name(class.name, method.name, params),
      parent: class_elements[class.name].id,
      layers: ["java"],
      attributes: %{
        "kind" => function_kind(method.name),
        "descriptor" => method.descriptor,
        "parameters" => params,
        "returns" => returns,
        "inherited" => types
      }
    )
  end

  defp steps(flow) do
    case SdmapJavaArchive.Steps.of(flow) do
      [] -> nil
      steps -> steps
    end
  end

  defp function_kind("<init>"), do: "constructor"
  defp function_kind("<clinit>"), do: "static_initializer"
  defp function_kind(_name), do: "method"

  # The generic forms, only where they say more than the erased ones. The
  # signature of a constructor of an inner class or enum leaves out the
  # parameters javac adds; its types do not line up with the descriptor's.
  defp generic_parameters(%{parameters: generic}, erased)
       when length(generic) == length(erased) and generic != erased,
       do: generic

  defp generic_parameters(_signature, _erased), do: nil

  defp generic_returns(%{returns: generic}, erased) when generic != erased, do: generic
  defp generic_returns(_signature, _erased), do: nil

  defp signature(descriptor) do
    case Descriptor.method(descriptor) do
      {:ok, result} -> result
      :error -> {[], "?"}
    end
  end

  # A plain getter or setter of a field of its own class (see
  # SdmapJavaArchive.ClassFile).
  defp property({:read, field}), do: %{"name" => field, "access" => "read"}
  defp property({:write, field}), do: %{"name" => field, "access" => "write"}
  defp property(_other), do: nil

  # A fluent setter: a plain one (see SdmapJavaArchive.ClassFile), one
  # that returns `self()` where every method that can run for it returns
  # `this`, or one that adds an element.
  defp fluent(%{property: {:fluent, field}}, _chains), do: %{"name" => field}

  defp fluent(%{chain: {:set, field, self}}, chains),
    do: if(returns_this(self, chains, 0) == :yes, do: %{"name" => field})

  defp fluent(%{chain: {:add, field}}, _chains), do: %{"name" => field, "adds" => true}
  defp fluent(_method, _chains), do: nil

  # What the analyzer needs to tell whether a method returns `this`: the
  # methods of the own classes and, for each, the methods that override
  # or implement it.
  defp chains(classes, hierarchy) do
    methods =
      for class <- classes, method <- class.methods, into: %{} do
        {{class.name, method.name, method.descriptor}, method}
      end

    by =
      Enum.group_by(Hierarchy.overrides(hierarchy), &elem(&1, 1), &elem(&1, 0))

    %{methods: methods, overriders: by}
  end

  # Whether a method returns `this` (`:yes`), may return anything else
  # (`:no`), or has no code that could run (`:none`): its own code and
  # that of every method overriding it count.
  defp returns_this(_ref, _chains, depth) when depth > 16, do: :no

  defp returns_this(ref, chains, depth) do
    found = [
      own_return(chains.methods[ref], chains, depth)
      | Enum.map(Map.get(chains.overriders, ref, []), &returns_this(&1, chains, depth + 1))
    ]

    cond do
      :no in found -> :no
      :yes in found -> :yes
      true -> :none
    end
  end

  # What a method's own code returns, by the same answers.
  defp own_return(nil, _chains, _depth), do: :no
  defp own_return(%{chain: :self}, _chains, _depth), do: :yes

  defp own_return(%{chain: {:self, next}}, chains, depth),
    do: if(returns_this(next, chains, depth + 1) == :yes, do: :yes, else: :no)

  defp own_return(%{access: access}, _chains, _depth),
    do: if("abstract" in access, do: :none, else: :no)

  # The parameters a constructor stores, as they are, in fields of its
  # class.
  defp stores(%{name: "<init>", parameter_fields: [_ | _] = fields}),
    do: for({index, name} <- fields, do: %{"parameter" => index, "name" => name})

  defp stores(_method), do: nil

  defp method_name(_class, "<clinit>", _params), do: "static initializer"

  defp method_name(class, name, params) do
    name = if name == "<init>", do: class |> String.split(".") |> List.last(), else: name
    "#{name}(#{Enum.map_join(params, ", ", &simple_type/1)})"
  end

  defp simple_type(type), do: type |> String.split(".") |> List.last()
end
