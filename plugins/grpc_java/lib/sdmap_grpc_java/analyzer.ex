# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapGrpcJava.Analyzer do
  @moduledoc """
  Analyzer `grpc_java`: gRPC in Java code that uses
  [grpc-java](https://github.com/grpc/grpc-java), for each artifact the
  `jar` analyzer found.

  It reads the classes that protoc's grpc-java plugin generated
  (`SdmapGrpcJava.Generated`), from the artifact's own classes and, for the
  generated classes that the artifact's code refers to but does not hold,
  from the libraries bundled below `BOOT-INF/lib/` or `WEB-INF/lib/` (only
  those classes, with the same limits as the artifact). It then looks at
  the artifact's own code (`SdmapGrpcJava.Code`).

  Enrichments, so that framework analyzers (such as those for Spring gRPC
  or grpc-spring) can build on them without reading generated code:

    * generated classes of the artifact: layer `grpc`, attribute `grpc`
      with `generated: true` and, on the outer class, its `service`;
      their methods that stand for a gRPC method: `grpc` with `role`
      (`descriptor`, `stub` or `service`), `address` and `streaming`
    * classes that implement a service: layer `grpc`, attribute `grpc`
      with the `implements` services; their implementing methods: layer
      `grpc`, attribute `grpc` with `role: "implementation"`, `address`
      and `streaming`
    * methods that call stub methods: attribute `grpc` with `requests`,
      the gRPC methods they call (`address`, `streaming`) and the class of
      the stub they call them on (`stub`), so that a framework analyzer can
      tell which channel the call goes through, and the source lines of
      those calls (`lines`, if the method has a control flow)
    * bundled libraries that hold generated classes: attribute `grpc`
      with their `services`
    * methods that create a message with its builder: attribute `steps`
      with a step `creation` of the layer `protobuf`
      (`SdmapGrpcJava.Messages`)

  Links, where plain grpc-java code sets up the server or the channel
  itself (heuristic, `heuristic: true`), each to an `operation` with
  technology `grpc`:

    * `exposes` from the implementing methods of a class that the code
      registers with a server builder (`addService(new GreeterService())`),
      or of a super class of one; namespace `null`, since a plain server
      does not name itself
    * `requests` from methods that call stub methods of a service whose
      stubs their class builds with a stub factory (`newBlockingStub(channel)`)
      on a channel with a constant target that it builds itself
      (`forTarget("dns:///orders:443")`) or gets from a channel factory
      of the artifact (`SdmapGrpcJava.Code.targets/2`); the namespace is the host of the
      target (`SdmapSpec.Contract.grpc_namespace/1`), and `lines` holds the
      source lines of the stub calls, and `clients` the channels to that
      host that the class builds. Several hosts give several links.

  For each class with exposing methods, a gRPC service `component`
  (`SdmapSdk.Grpc.services/4`) that represents the class (its bean, if a
  framework analyzer makes one, comes later and is not represented here).

  The setup of gRPC (`SdmapSdk.Grpc.setup/4`) that plain grpc-java code
  builds itself, each thing a `component` that represents the methods
  building it:

    * a `server` (key `grpc_java server`), built by the methods that call
      `addService` on a server builder; its port is not read, since the
      bytecode holds it as a number, not as configuration
    * a `channel` for each constant target passed to a channel builder
      (key `grpc_java channel <target>`), with `target` and `namespace`
    * a `stub` for each stub class built with a stub factory
      (key `grpc_java stub <stub class>`), with `stub`

    * an `interceptor` for each class implementing `io.grpc.ServerInterceptor`
      or `io.grpc.ClientInterceptor` that the code applies (key
      `grpc_java interceptor <class>`, with `side`), representing the
      class, with `intercepts` links: to the services passed to
      `ServerInterceptors.intercept` with it, to every service registered
      by plain code if it is applied on a server builder (`global: true`),
      and to the channels that the applying method builds for
      `ClientInterceptors.intercept` or `intercept` on a channel builder;
      `order` where the call fixes it (the interceptor that runs first
      gets 0); found by pairing calls, so `heuristic: true`

    * a `descriptors` thing (key `grpc_java descriptors`, named "gRPC
      generated code") representing the outer classes (`…Proto`) that
      embed the descriptors of the artifact's `.proto` files and the
      generated service classes (`…Grpc`)

  Messages: the descriptor that each generated outer class embeds
  (`SdmapGrpcJava.Descriptors`, also from bundled libraries) gives a
  `data_type` for each message and enum (`SdmapSdk.Grpc.data_type_key/1`),
  with its fields or values and its generated Java class, representing
  the classes generated for it that the artifact holds. Each operation
  this analyzer creates `carries` its request and response message, and
  the gRPC methods in the enrichments name them (`request`, `response`),
  so that framework analyzers can do the same. A descriptor that cannot
  be read is a warning (`invalid_descriptor`).

  A method that builds more than one of them is represented by the first,
  in this order (a constructor that builds a channel and a stub on it by
  the channel), since an element has at most one representer. Channels
  and stubs that a framework builds are its analyzer's.

  ## One source for each statement

  Several analyzers describe gRPC in the same artifact: this one and the
  analyzers of frameworks built on grpc-java. They must not contradict
  each other, so each statement has one source:

    * what a generated method stands for, what a class implements and
      what a method calls: only this analyzer, as enrichments (which no
      later analyzer can change);
    * a link of a service or client that plain grpc-java code sets up
      completely itself (server builder, channel builder with a constant
      target): only this analyzer;
    * a link of a service that a framework registers, or of a stub that a
      framework injects or whose channel a framework provides: only the
      framework's analyzer, which reads the enrichments above and does
      not link a method that this analyzer already linked to the same
      gRPC method.

  So this analyzer makes no link where it would have to guess: a stub
  on a channel it cannot see gets none, rather than one with an unknown
  namespace next to the framework's one with a known namespace.

  Problems are warnings: a generated class that the code refers to and
  that neither the artifact nor a bundled library holds
  (`generated_class_missing`), a bundled library that cannot be read
  (`invalid_library`), an artifact that cannot be read (`invalid_jar`).

  ## Options

  `max_entries`, `max_entry_size`, `max_total_size` and `max_ratio`, as
  for the `jar` analyzer.
  """

  @behaviour SdmapSdk.Analyzer

  alias SdmapGrpcJava.{Code, Descriptors, Generated, Messages}
  alias SdmapJavaArchive.{ClassFile, Zip}
  alias SdmapJavaFlow.{Classes, Texts}
  alias SdmapSdk.{Analyzer.Contribution, Diagnostic, Element, Enrichment, Link}
  alias SdmapSpec.Contract

  @limit_keys ~w(max_entries max_entry_size max_total_size max_ratio)
  # What enrichments record of a gRPC method.
  @rpc_members [:address, :streaming, :request, :response]
  # Bytes that a class file using grpc-java or generated gRPC classes holds.
  @markers ["io/grpc/", "Grpc$", "internalBuildGeneratedFileFrom"]

  @impl true
  def type, do: "grpc_java"

  @impl true
  def sdk_version, do: "0.1.0"

  @impl true
  def requires, do: ["jar"]

  @impl true
  def provides,
    do: [
      "carries:grpc",
      "unit.grpc",
      "component",
      "data_type",
      "exposes:grpc",
      "intercepts",
      "library.grpc",
      "function.grpc",
      "function.steps",
      "operation:grpc",
      "represents",
      "requests:grpc"
    ]

  @impl true
  def reads, do: ["artifact", "unit", "library", "function"]

  @doc """
  Applies if the `jar` analyzer found grpc-java: a bundled library of the
  Maven group `io.grpc`, a class generated by grpc-java (annotated
  `@GrpcGenerated`), or a class whose super class, interfaces or fields
  are generated gRPC classes.
  """
  @impl true
  def applies?(input) do
    Enum.any?(input.elements, fn
      %{type: "library", attributes: %{"group" => "io.grpc"}} -> true
      %{type: "unit", attributes: attributes} -> grpc_class?(attributes)
      _ -> false
    end)
  end

  defp grpc_class?(attributes) do
    annotations = attributes["annotations"] || []
    types = [attributes["super"] | attributes["interfaces"] || []]
    fields = for f <- attributes["fields"] || [], do: f["type"]

    Enum.any?(annotations, &(&1["type"] == "io.grpc.stub.annotations.GrpcGenerated")) or
      Enum.any?(types ++ fields, &(is_binary(&1) and Generated.outer(&1) != nil))
  end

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

  defp option_error(key, _value), do: [{"/" <> key, "is not an option of the grpc_java analyzer"}]

  @impl true
  def analyze(input) do
    limits =
      Map.merge(
        Zip.default_limits(),
        Map.new(input.options, fn {k, v} -> {String.to_existing_atom(k), v} end)
      )

    artifacts = for e <- input.elements, e.type == "artifact", into: %{}, do: {e.source, e}

    results =
      for source <- Enum.sort_by(input.sources, & &1.id),
          source.type == "jar",
          artifact = artifacts[source.id],
          artifact != nil,
          do: analyze_artifact(artifact, input, limits)

    elements = results |> Enum.flat_map(& &1.elements) |> Enum.sort_by(& &1.id)
    messages = for %{type: "data_type"} = e <- elements, do: e.attributes["java"]["class"]

    {:ok,
     %Contribution{
       elements: elements,
       links:
         results
         |> Enum.flat_map(& &1.links)
         |> Enum.uniq_by(&Link.sort_key/1)
         |> Enum.sort_by(&Link.sort_key/1),
       enrichments:
         results
         |> Enum.flat_map(& &1.enrichments)
         |> Kernel.++(Messages.enrichments(input.elements, messages))
         |> Enum.group_by(& &1.element)
         |> Enum.sort()
         |> Enum.map(fn {_id, parts} -> Enum.reduce(parts, &joined/2) end),
       diagnostics: Enum.flat_map(results, & &1.diagnostics)
     }}
  end

  # A method gets all that is found about it in one enrichment.
  defp joined(more, enrichment) do
    Enrichment.new(enrichment.element,
      layers: enrichment.layers ++ more.layers,
      attributes: Map.merge(enrichment.attributes, more.attributes)
    )
  end

  @empty %{elements: [], links: [], enrichments: [], diagnostics: []}

  defp analyze_artifact(artifact, input, limits) do
    source = artifact.source
    loc = %{"source" => source, "item" => "artifact"}

    with prefix when is_binary(prefix) <- classpath_root(artifact),
         {:ok, bytes} <- input.read.(source, "artifact"),
         {:ok, entries, _problems} <- Zip.entries(bytes, limits) do
      archive = %{bytes: bytes, entries: entries, prefix: prefix, limits: limits, loc: loc}
      elements = Enum.filter(input.elements, &(&1.source == source))
      build(artifact, elements, archive, input.links)
    else
      nil ->
        @empty

      {:error, reason} ->
        %{
          @empty
          | diagnostics: [Diagnostic.warning(:invalid_jar, "cannot read the JAR: #{reason}", loc)]
        }
    end
  end

  # An EAR holds its classes in its modules, which have maps of their own.
  defp classpath_root(artifact) do
    case artifact.attributes["layout"] do
      "spring-boot" -> "BOOT-INF/classes/"
      "war" -> "WEB-INF/classes/"
      "ear" -> nil
      _ -> ""
    end
  end

  ## Building

  defp build(artifact, elements, archive, existing) do
    by_key = Map.new(elements, &{&1.key, &1})

    own_classes =
      elements
      |> Enum.filter(&(&1.type == "unit" and not Map.has_key?(&1.attributes, "origin")))
      |> Enum.sort_by(& &1.key)

    parsed = parse_own(own_classes, archive)
    own_generated = Generated.table(parsed)
    {own_protos, rest} = Enum.split_with(parsed, &proto_class?/1)
    code = Enum.reject(rest, &Generated.generated?(own_generated, &1.name))

    missing =
      code
      |> Enum.flat_map(&referenced_outers/1)
      |> Enum.uniq()
      |> Enum.reject(&Map.has_key?(own_generated.services, &1))
      |> Enum.sort()

    {bundled, libraries, lib_problems} = bundled_generated(missing, archive)
    {bundled_protos, bundled} = Enum.split_with(bundled, &proto_class?/1)
    generated = parsed |> Enum.filter(&Generated.generated?(own_generated, &1.name))
    {files, descriptor_problems} = Descriptors.read(own_protos ++ bundled_protos)
    table = generated |> Kernel.++(bundled) |> Generated.table() |> with_messages(files)

    types =
      Map.new(
        own_type_entries(own_classes) ++
          for(c <- generated ++ bundled, do: {c.name, {c.super, c.interfaces}})
      )

    implementations = Code.implementations(code, types, table)
    calls = Code.calls(code, table)

    channels =
      Code.channels(code, by_key, fn -> texts(own_classes, elements, archive, existing) end)

    facts = %{
      implementations: implementations,
      calls: calls,
      registered: Code.registered(code),
      factories: Code.stub_factories(code, table),
      targets: Code.targets(code, channels),
      types: types,
      by_key: by_key
    }

    {data_types, type_links} =
      data_types(artifact, Descriptors.data_types(files), by_key, existing)

    {operations, links} =
      links(artifact, Map.put(facts, :data_types, Map.new(data_types, &{&1.id, &1})))

    enrichments =
      enrichments(%{
        by_key: by_key,
        table: table,
        own_generated: generated,
        implementations: implementations,
        calls: calls,
        libraries: libraries,
        elements: elements
      })

    still_missing = Enum.reject(missing, &Map.has_key?(table.services, &1))

    by_id = Map.new(elements ++ operations ++ data_types, &{&1.id, &1})
    {services, represents} = SdmapSdk.Grpc.services(artifact, links, by_id, existing)

    interceptions =
      code |> Code.interceptions(types) |> Enum.filter(&Map.has_key?(by_key, &1.interceptor))

    {setup, builds} =
      SdmapSdk.Grpc.setup(
        artifact,
        setup_things(code, own_channels(channels, facts), table, by_key) ++
          interceptor_things(interceptions, by_key) ++
          descriptor_things(own_protos, own_generated, by_key),
        Map.merge(by_id, Map.new(services, &{&1.id, &1})),
        existing ++ represents ++ type_links
      )

    intercepts = intercepts(artifact, interceptions, channels, services, by_key, by_id)

    %{
      elements: operations ++ data_types ++ services ++ setup,
      links: links ++ type_links ++ represents ++ builds ++ intercepts,
      enrichments: enrichments,
      diagnostics:
        lib_problems ++
          missing_warnings(still_missing, archive.loc) ++
          descriptor_warnings(descriptor_problems, archive.loc)
    }
  end

  defp own_type_entries(classes) do
    for c <- classes,
        do: {c.key, {c.attributes["super"], c.attributes["interfaces"] || []}}
  end

  # The artifact's own classes that use grpc-java or generated classes,
  # parsed; classes that cannot be read are left to the jar analyzer's
  # diagnostics.
  defp parse_own(classes, archive) do
    names = Map.new(archive.entries, &{&1.name, &1})

    for c <- classes,
        entry = names[archive.prefix <> class_path(c.key) <> ".class"],
        entry != nil,
        {:ok, bytes} <- [Zip.read(archive.bytes, entry)],
        :binary.match(bytes, @markers) != :nomatch,
        {:ok, parsed} <- [ClassFile.parse(bytes, addresses: Code.channel_targets())],
        do: parsed
  end

  # What follows the targets of channels through the artifact's methods.
  defp texts(classes, elements, archive, links) do
    entries = Map.new(archive.entries, &{&1.name, &1})
    calls = Enum.filter(links, &(&1.type == "calls"))

    classes
    |> Classes.index(Enum.filter(elements, &(&1.type == "function")))
    |> Texts.context(
      Map.new(elements, &{&1.id, &1}),
      Enum.group_by(calls, & &1.to, & &1.from),
      &read_class(archive, entries, &1)
    )
  end

  defp read_class(archive, entries, class) do
    with %{} = entry <- entries[archive.prefix <> class_path(class.key) <> ".class"],
         do: Zip.read(archive.bytes, entry)
  end

  defp class_path(name), do: String.replace(name, ".", "/")

  defp referenced_outers(class) do
    names =
      [class.super | class.interfaces] ++
        class.references ++ for(m <- class.methods, {owner, _, _} <- m.calls, do: owner)

    for name <- names, is_binary(name), outer = Generated.outer(name), outer != nil, do: outer
  end

  ## Generated classes in bundled libraries

  defp bundled_generated([], _archive), do: {[], %{}, []}

  defp bundled_generated(missing, archive) do
    wanted = MapSet.new(missing)

    libs =
      archive.entries
      |> Enum.filter(&library_entry?/1)
      |> Enum.sort_by(& &1.name)

    # One library per scheduler, in their order: the result is the same.
    results =
      libs
      |> SdmapSdk.Parallel.stream(&{&1.name, library_classes(&1, wanted, archive)})
      |> Enum.to_list()

    classes = for {_, {:ok, list}} <- results, c <- list, do: c

    libraries =
      for {path, {:ok, list}} <- results,
          services = list |> Generated.table() |> Map.get(:services) |> Map.values(),
          services != [],
          into: %{},
          do: {path, services |> Enum.uniq() |> Enum.sort()}

    problems =
      for {path, {:error, reason}} <- results do
        Diagnostic.warning(
          :invalid_library,
          "cannot read the bundled library #{path}: #{reason}",
          Map.put(archive.loc, "path", path)
        )
      end

    {classes, libraries, problems}
  end

  defp library_entry?(%{name: name}) do
    String.ends_with?(name, ".jar") and
      (String.starts_with?(name, "BOOT-INF/lib/") or String.starts_with?(name, "WEB-INF/lib/"))
  end

  defp library_classes(lib, wanted, archive) do
    with {:ok, bytes} <- Zip.read(archive.bytes, lib),
         {:ok, entries, _problems} <- Zip.entries(bytes, archive.limits) do
      packages = MapSet.new(wanted, &package/1)

      classes =
        for e <- Enum.sort_by(entries, & &1.name),
            String.ends_with?(e.name, ".class"),
            name = e.name |> String.trim_trailing(".class") |> String.replace("/", "."),
            generated <- [MapSet.member?(wanted, Generated.outer(name))],
            generated or MapSet.member?(packages, package(name)),
            {:ok, class_bytes} <- [Zip.read(bytes, e)],
            generated or Descriptors.candidate?(class_bytes),
            {:ok, parsed} <- [ClassFile.parse(class_bytes)],
            do: parsed

      {:ok, classes}
    end
  end

  defp package(class), do: class |> String.split(".") |> Enum.drop(-1) |> Enum.join(".")

  defp missing_warnings(missing, loc) do
    for outer <- missing do
      Diagnostic.warning(
        :generated_class_missing,
        "the code refers to the generated gRPC class #{outer}, which neither the artifact " <>
          "nor a bundled library holds; its stubs and services are not mapped",
        loc
      )
    end
  end

  ## Messages

  # An outer class that protoc's Java generator writes for a `.proto`
  # file: its static initializer builds the file's descriptor.
  defp proto_class?(class) do
    Enum.any?(class.methods, fn m ->
      m.name == "<clinit>" and
        Enum.any?(m.calls, &match?({_, "internalBuildGeneratedFileFrom", _}, &1))
    end)
  end

  # The table's gRPC methods with the full names of the messages they take
  # and give, where a descriptor names them.
  defp with_messages(table, files) do
    by_address = Descriptors.messages_by_address(files)

    methods =
      Map.new(table.methods, fn {ref, {role, rpc}} ->
        rpc =
          case by_address[rpc.address] do
            {request, response} -> Map.merge(rpc, %{request: request, response: response})
            nil -> rpc
          end

        {ref, {role, rpc}}
      end)

    %{table | methods: methods}
  end

  # The class generated for a message or enum, and the message's builder.
  defp java(%{kind: "message", java_class: class}),
    do: %{"class" => class, "builder" => class <> "$Builder"}

  defp java(%{java_class: class}), do: %{"class" => class}

  # A data_type for each message and enum, representing the classes
  # generated for it that the artifact holds and nothing represents yet:
  # the class, its builder and anonymous nested classes (parsers), and its
  # `…OrBuilder` interface.
  defp data_types(artifact, types, by_key, existing) do
    taken = MapSet.new(for l <- existing, l.type == "represents", do: l.to)

    elements =
      for t <- types do
        grpc =
          for {k, v} <- [
                {"kind", t.kind},
                {"name", t.name},
                {"file", t.file},
                {"fields", t.fields},
                {"values", t.values}
              ],
              v != nil,
              into: %{},
              do: {k, v}

        Element.new("data_type", artifact.source, SdmapSdk.Grpc.data_type_key(t.name),
          name: t.java_class |> String.split(".") |> List.last() |> String.replace("$", "."),
          parent: artifact.id,
          layers: ["grpc"],
          attributes: %{
            "grpc" => grpc,
            "java" => java(t),
            "shown_in" => "gRPC messages"
          }
        )
      end

    links =
      for e <- elements,
          class = e.attributes["java"]["class"],
          c <- generated_for(class, by_key),
          not MapSet.member?(taken, c.id),
          do: Link.new("represents", e.id, c.id)

    {elements, links}
  end

  defp generated_for(class, by_key) do
    for {key, e} <- by_key,
        e.type == "unit",
        key == class or key == class <> "OrBuilder" or key == class <> "$Builder" or
          Regex.match?(~r/\A#{Regex.escape(class)}\$[0-9]+\z/, key),
        do: e
  end

  # The generated classes of the artifact other than messages, as one
  # thing of the setup: the outer classes that hold the descriptors of its
  # `.proto` files and the service classes (`…Grpc`, with their stubs and
  # service bases nested in them).
  defp descriptor_things(protos, generated, by_key) do
    names = Enum.map(protos, & &1.name) ++ Map.keys(generated.services)

    case for(n <- Enum.sort(names), e = by_key[n], e != nil, do: e) do
      [] ->
        []

      classes ->
        [thing("grpc_java descriptors", "gRPC generated code", "descriptors", %{}, classes)]
    end
  end

  defp descriptor_warnings(problems, loc) do
    for {class, reason} <- problems do
      Diagnostic.warning(
        :invalid_descriptor,
        "cannot read the protobuf descriptor that #{class} embeds: #{inspect(reason)}",
        Map.put(loc, "class", class)
      )
    end
  end

  ## Contracts and links

  defp links(artifact, facts) do
    exposed = exposed(facts)
    requested = requested(facts)

    rpcs =
      (exposed ++ requested)
      |> Enum.map(fn {_type, _method, ns, rpc, _channels} -> {ns, rpc} end)
      |> Enum.uniq_by(fn {ns, rpc} -> {ns, rpc.address} end)

    operations =
      Map.new(rpcs, fn {ns, rpc} -> {{ns, rpc.address}, operation(artifact, ns, rpc)} end)

    links =
      for {type, method, ns, rpc, channels} <- exposed ++ requested,
          element = facts.by_key[method_key(method)],
          element != nil,
          uniq: true do
        attributes =
          %{"heuristic" => true}
          |> Map.merge(lines(type, element, rpc, facts.calls))
          |> Map.merge(clients(artifact, channels))

        Link.new(type, element.id, operations[{ns, rpc.address}].id, attributes)
      end

    used = MapSet.new(links, & &1.to)

    carries =
      for {ns, rpc} <- rpcs,
          op = operations[{ns, rpc.address}],
          MapSet.member?(used, op.id),
          link <- SdmapSdk.Grpc.carries(op, rpc[:request], rpc[:response], facts.data_types),
          do: link

    {operations |> Map.values() |> Enum.filter(&MapSet.member?(used, &1.id)), links ++ carries}
  end

  # The source lines of the stub calls behind a request, from the calling
  # method's control flow (left out if it has none).
  defp lines("requests", element, rpc, calls) do
    refs =
      for {method, %{address: address}, _, {owner, name, descriptor}} <- calls,
          method_key(method) == element.key and address == rpc.address,
          into: MapSet.new(),
          do: owner <> "#" <> name <> descriptor

    case call_lines(element, refs) do
      [] -> %{}
      lines -> %{"lines" => lines}
    end
  end

  defp lines(_type, _element, _rpc, _calls), do: %{}

  # The sorted source lines of the calls of `refs` (owner#name descriptor)
  # in the control flow of a method.
  defp call_lines(element, refs) do
    nodes = get_in(element.attributes, ["control_flow", "nodes"]) || []

    lines =
      for %{"kind" => "call", "method" => m, "line" => line} <- nodes,
          MapSet.member?(refs, m),
          uniq: true,
          do: line

    Enum.sort(lines)
  end

  # Implementations in classes that the code registers, or that a
  # registered class extends.
  defp exposed(facts) do
    served =
      Enum.reduce(facts.registered, MapSet.new(), fn class, acc ->
        acc |> MapSet.put(class) |> MapSet.union(MapSet.new(Code.ancestors(class, facts.types)))
      end)

    for {{class, _m} = method, rpc} <- facts.implementations,
        MapSet.member?(served, class),
        do: {"exposes", method, nil, rpc, []}
  end

  # Calls of stubs that the calling class builds itself on a channel that
  # it builds itself or gets from a channel factory, one per host. A stub
  # built on a channel from elsewhere (a parameter, a framework's channel
  # factory) or built in another class gets no link here, so that the
  # framework's analyzer is the only one to say where it goes. Each with
  # the keys of the channels to that host that the stub may be built on.
  defp requested(facts) do
    for {{class, _} = method, rpc, outer, _call} <- facts.calls,
        class in Map.get(facts.factories, outer, []),
        {ns, channels} <- namespaces([class], facts.targets),
        do: {"requests", method, ns, rpc, channels}
  end

  defp namespaces(builders, targets) do
    builders
    |> Enum.flat_map(&Map.get(targets, &1, []))
    |> Enum.group_by(&Contract.grpc_namespace/1, &channel_key/1)
    |> Enum.map(fn {ns, keys} -> {ns, keys |> Enum.uniq() |> Enum.sort()} end)
    |> Enum.sort_by(fn {ns, _} -> ns || "" end)
  end

  # The `clients` of a request: the ids of the channels it goes through.
  defp clients(_artifact, []), do: %{}

  defp clients(artifact, keys),
    do: %{
      "clients" =>
        keys
        |> Enum.map(&SdmapSpec.Id.element_id("component", artifact.source, &1))
        |> Enum.sort()
    }

  defp channel_key(target),
    do: "grpc_java channel " <> (SdmapSdk.Grpc.channel_members(nil, target)["target"] || target)

  defp operation(artifact, ns, rpc) do
    Element.new("operation", artifact.source, Contract.key("grpc", ns, rpc.address),
      name: SdmapSdk.Grpc.names(rpc.address)["short_name"],
      parent: artifact.id,
      layers: ["grpc"],
      attributes:
        Map.merge(SdmapSdk.Grpc.names(rpc.address), %{
          "contract" => Contract.attribute("call", "grpc", ns, rpc.address),
          "grpc" => rpc_attribute(rpc, [:service, :method, :streaming])
        })
    )
  end

  defp method_key({class, m}), do: class <> "#" <> m.name <> m.descriptor

  defp rpc_attribute(rpc, members) do
    for k <- members, v = Map.get(rpc, k), v != nil, into: %{}, do: {Atom.to_string(k), v}
  end

  ## Setup

  # The channels of the setup: those with a constant target, and those that
  # a request goes through. Another one, such as a channel bean, is left to
  # the framework's analyzer.
  defp own_channels(channels, facts) do
    used = for {_, _, _, _, keys} <- requested(facts), key <- keys, into: MapSet.new(), do: key
    Enum.filter(channels, &(&1.constant? or channel_key(&1.target) in used))
  end

  # What plain grpc-java code builds itself: one server (the methods that
  # register services with a server builder), one channel per known
  # target, and one stub per stub class built with a stub factory. In
  # this order, so that a method that builds a channel and a stub on it is
  # represented by the channel.
  defp setup_things(code, channels, table, by_key) do
    elements = fn located ->
      for l <- located, e = by_key[method_key(l)], e != nil, do: e
    end

    servers =
      case Code.servers(code) do
        [] -> []
        located -> [SdmapSdk.Grpc.server("grpc_java", nil, [], elements.(located))]
      end

    channels =
      for {target, located} <-
            channels |> Enum.map(&{&1.built, &1.target}) |> Enum.uniq() |> group() do
        members = SdmapSdk.Grpc.channel_members(nil, target)
        name = members["target"] || target

        thing(channel_key(target), name, "channel", members, elements.(located))
      end

    stubs =
      for {stub, located} <- group(Code.stubs(code, table)) do
        thing(
          "grpc_java stub " <> stub,
          simple_name(stub),
          "stub",
          %{"stub" => stub},
          elements.(located)
        )
      end

    servers ++ channels ++ stubs
  end

  # A setup component for each interceptor class that the code applies,
  # representing the class.
  defp interceptor_things(interceptions, by_key) do
    for {class, [first | _]} <- interceptions |> Enum.group_by(& &1.interceptor) |> Enum.sort() do
      element = by_key[class]
      SdmapSdk.Grpc.interceptor("grpc_java", class, element.name, first.side, [element])
    end
  end

  # The intercepts links: to the services constructed with the interceptor,
  # to every service of the code's server, or to the channels that the
  # applying method builds.
  defp intercepts(artifact, interceptions, channels, services, by_key, by_id) do
    service_keys = MapSet.new(services, & &1.key)
    targets = Enum.group_by(channels, &method_key(&1.built), & &1.target)

    for i <- interceptions,
        {to_key, global} <- intercepted_keys(i, service_keys, targets),
        Map.has_key?(by_key, i.interceptor),
        uniq: true,
        do:
          SdmapSdk.Grpc.intercepts(artifact, "grpc_java", i.interceptor, to_key,
            from: SdmapSdk.Grpc.intercept_call(artifact, i.interceptor, by_id),
            global: global,
            order: i.order,
            heuristic: true
          )
  end

  defp intercepted_keys(%{scope: {:services, classes}}, service_keys, _targets) do
    for c <- classes,
        key = SdmapSdk.Grpc.service_key(c),
        MapSet.member?(service_keys, key),
        do: {key, false}
  end

  defp intercepted_keys(%{scope: :server}, service_keys, _targets),
    do: for(key <- Enum.sort(service_keys), do: {key, true})

  defp intercepted_keys(%{scope: :channels, method: method}, _service_keys, targets) do
    for target <- Map.get(targets, method_key(method), []) do
      members = SdmapSdk.Grpc.channel_members(nil, target)
      {"grpc_java channel " <> (members["target"] || target), false}
    end
  end

  defp group(pairs) do
    pairs
    |> Enum.group_by(&elem(&1, 1), &elem(&1, 0))
    |> Enum.sort_by(&elem(&1, 0))
  end

  defp thing(key, name, kind, members, methods) do
    %{
      framework: "grpc_java",
      key: key,
      name: name,
      kind: kind,
      members: members,
      resolved_from: [],
      methods: methods
    }
  end

  defp simple_name(class), do: class |> String.split([".", "$"]) |> List.last()

  ## Enrichments

  defp enrichments(facts) do
    (generated(facts) ++ implementing(facts) ++ calling(facts) ++ libraries(facts))
    |> Enum.group_by(&elem(&1, 0))
    |> Enum.map(fn {id, parts} ->
      Enrichment.new(id,
        layers: Enum.flat_map(parts, &elem(&1, 1)),
        attributes: %{
          "grpc" => parts |> Enum.map(&elem(&1, 2)) |> Enum.reduce(&Map.merge(&2, &1))
        }
      )
    end)
  end

  defp generated(facts) do
    generated_classes =
      for c <- facts.own_generated,
          element = facts.by_key[c.name],
          element != nil do
        service = facts.table.services[c.name]

        attrs =
          if service,
            do: %{"generated" => true, "service" => service},
            else: %{"generated" => true}

        {element.id, ["grpc"], attrs}
      end

    generated_methods =
      for {{class, name, descriptor}, {role, rpc}} <- facts.table.methods,
          element = facts.by_key[class <> "#" <> name <> descriptor],
          element != nil,
          do:
            {element.id, ["grpc"],
             Map.put(rpc_attribute(rpc, @rpc_members), "role", Atom.to_string(role))}

    generated_classes ++ generated_methods
  end

  defp implementing(facts) do
    implementing_classes =
      facts.implementations
      |> Enum.group_by(fn {{class, _}, _} -> class end, fn {_, rpc} -> rpc.service end)
      |> Enum.flat_map(fn {class, services} ->
        case facts.by_key[class] do
          nil -> []
          e -> [{e.id, ["grpc"], %{"implements" => services |> Enum.uniq() |> Enum.sort()}}]
        end
      end)

    implementing_methods =
      for {method, rpc} <- facts.implementations,
          element = facts.by_key[method_key(method)],
          element != nil,
          do:
            {element.id, ["grpc"],
             Map.put(rpc_attribute(rpc, @rpc_members), "role", "implementation")}

    implementing_classes ++ implementing_methods
  end

  # Each request with the source lines of its stub calls (`lines`, left
  # out if the method has no control flow), so that outputs can place it.
  defp calling(facts) do
    facts.calls
    |> Enum.group_by(fn {method, _, _, _} -> method_key(method) end)
    |> Enum.flat_map(fn {key, calls} ->
      case facts.by_key[key] do
        nil -> []
        e -> [{e.id, [], %{"requests" => requests(e, calls)}}]
      end
    end)
  end

  defp requests(element, calls) do
    calls
    |> Enum.group_by(
      fn {_, rpc, _, {stub, _, _}} -> Map.put(rpc_attribute(rpc, @rpc_members), "stub", stub) end,
      fn {_, _, _, {owner, name, descriptor}} -> owner <> "#" <> name <> descriptor end
    )
    |> Enum.map(fn {request, refs} ->
      case call_lines(element, MapSet.new(refs)) do
        [] -> request
        lines -> Map.put(request, "lines", lines)
      end
    end)
    |> Enum.sort_by(&{&1["address"], &1["stub"]})
  end

  defp libraries(facts) do
    for e <- facts.elements,
        e.type == "library",
        services = facts.libraries[e.attributes["path"]],
        services != nil,
        do: {e.id, [], %{"services" => services}}
  end
end
