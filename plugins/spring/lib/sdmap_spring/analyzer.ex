# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.Analyzer do
  @moduledoc """
  Analyzer `spring`: adds what a Spring (Boot) application offers to the
  outside, and Spring's view of its classes, to the map of each artifact
  the `jar` analyzer found.

  It reads the Java elements of the map (classes, methods, annotations with
  their values) and, through `SdmapJavaArchive`, the files of the JAR below
  its classpath root (`BOOT-INF/classes/`, `WEB-INF/classes/`, or the JAR's
  root; an EAR has none, its files are in its modules). Nothing is
  executed.

  New elements, each a child of the artifact:

    * `operation` (technology `http`) for each HTTP method and path that
      a controller or a JAX-RS resource declares (see `SdmapSpring.Web` and
      `SdmapSpring.JaxRs`), with `exposes` links from the handler methods,
      and that Spring Data REST serves for an exported repository (see
      `SdmapSpring.DataRest`), with `exposes` links from the repository or
      its query method
    * `config_property` for each key defined in `application.properties`
      or `application-<profile>.properties`, or their YAML forms (`.yml`,
      `.yaml`, read by `SdmapSpringConfig.Yaml`), also under `config/`, or read
      by `@Value` or a `@ConfigurationProperties` class, or required from
      the environment. Only keys are recorded, never values; attributes
      `required` and `secret` say what the environment
      must give (see `SdmapSpring.Environment`)
    * `config_source` (technology `env`, `jvm_property`, `argument` or
      `file`) for each way in which the environment gives a required key,
      a file the application loads from outside the artifact, or a
      variable or property the code reads itself, with `requires` and
      `binds` links (see `SdmapSpring.Environment`)
    * `dataset` (technology `sql`) for each table created by a schema
      file (`schema.sql` or `schema-<platform>.sql`, in any folder),
      in the namespace of the application: for a module, of each
      application that bundles it (`SdmapSql.homes/2`), as a child of that
      application. A table that the `flyway` or `jpa` analyzer found gets
      the attribute `spring` with its `schema_files` instead
    * `template` for each file below `templates/`, each file below the
      folder of `spring.thymeleaf.prefix` (in any profile) with its
      `suffix`, and, in a WAR, each JSP of the web application (`.jsp`,
      `.jspx`, `.jspf`), whose view name comes from the view resolvers
      declared in Spring XML
    * `trigger` (technology `schedule`) for each schedule of a
      `@Scheduled` annotation, with `handles` links from its methods
    * `trigger` (technology `startup`) for the start of the application,
      with `handles` links from the methods of beans that Spring calls
      then (`SdmapSpring.Startup`)
    * `requests` links from a method that lets Spring Security
      authenticate to the methods of the beans that Spring Security asks
      (`SdmapSpring.Authentication`)
    * a `represents` link from each template to the `resource_file` of
      its file, which the `jar` analyzer records for every file of the
      artifact (`SdmapJar.Files`)
    * `reads_resource` links from methods to the resource files they read through
      Spring's `Resource` (`classpath:` locations, `ClassPathResource`,
      `getResources("classpath*:…")`), and `dataset` elements of the
      technology `file` with `reads` and `writes` links for `file:`
      locations and `FileSystemResource`; see `SdmapSpring.Resources`
    * `trigger` (technology `file`) for each folder that a Spring
      Integration file inbound adapter polls (Java DSL
      `Files.inboundAdapter`, `FileReadingMessageSource`, XML
      `int-file:inbound-channel-adapter`), with heuristic `handles` links
      from the code it starts; see `SdmapSpring.FileTriggers`

    * `channel` (technology `kafka`, `amqp` or `jms`) for each Kafka
      topic, RabbitMQ queue or JMS destination that a listener method
      names, with `listens` links from the listener methods, and for each
      Kafka topic a method sends to (`@SendTo`, `KafkaTemplate.send`,
      `sendDefault`), with `publishes` links (`heuristic: true` for those
      found in the bytecode, and the source `lines` of the calls that
      send); see `SdmapSpring.Messaging`. Placeholders in
      channel names are resolved per profile; the namespace of a Kafka
      topic is its cluster, from `spring.kafka.bootstrap-servers`
    * `channel` (technology `spring_event`) for each Spring application
      event class that a method publishes (`publishEvent`,
      `multicastEvent`, the return value of an event listener, or the
      domain events of the aggregate that a Spring Data repository method
      saves or deletes; a method that publishes its parameter leaves that
      to its callers) or listens
      to (`@EventListener`, `@TransactionalEventListener`,
      `@ApplicationModuleListener`, `ApplicationListener`, also as a
      lambda or a method reference that a `@Bean` method returns, and
      heuristically `SmartApplicationListener` and
      `GenericApplicationListener`), as an element of the application in
      its namespace, for a module of each application that bundles it
      (`SdmapSql.homes/2`), with `publishes` links (`heuristic: true`
      where the class is a declared type or one of several, and the source
      `lines`) and `listens` links (`synchronous`, `phase`, `condition`);
      a listener also listens on the channels of the published subtypes of
      its event class (one of `ApplicationEvent` or of `Object` on every
      channel, one of `PayloadApplicationEvent` without a payload class on
      those of the payloads), and with `heuristic: true` on the channel of each
      class above it that is published as a declared type, also where
      another `jar` source of its application publishes. Warning
      `unresolved_event_type` for a `publishEvent` whose event class is
      not known (see `SdmapSpring.Events`)
    * `operation` (technology `http`) for each service, HTTP method and
      path that a Feign client requests (see `SdmapSpring.Clients`), with
      `requests` links from the client's methods; its namespace is the
      service if the client names it plainly
    * `operation` (technology `http`) for each request of an HTTP
      interface (`@HttpExchange`), a `RestTemplate`, a `RestClient` or a
      `WebClient` (see `SdmapSpring.HttpClients`), with `requests` links
      from the requesting methods (`heuristic: true` for those found in
      the bytecode, and the source `lines` of the calls that request);
      its namespace is the host of the URL; a request names the client
      bean it is made on (`clients`)
    * the setup of HTTP (`setup http`): a `client` for each `@Bean`
      method that builds a `RestTemplate`, `RestClient` or `WebClient`,
      and an `interceptor` for each class it registers, with `intercepts`
      links in the order registered (see `SdmapSpring.HttpClientSetup`)
    * the setup of Kafka (`setup kafka`): a `template` for each Kafka
      template and a `listener_factory` for each listener container
      factory, and an `interceptor` for what they
      register, with `intercepts` links to the templates (which Kafka
      `publishes` links name in `clients`) and to the listener methods
      the factories run (see `SdmapSpring.MessagingSetup`)

    * `reads`, `writes` and `requests` links of Spring Data repositories
      and Spring JDBC to the tables (`dataset`) and stored routines
      (`operation`, technology `sql`) of the map, with an `operation` for a
      routine the map does not know (see `SdmapSpring.Data`)
    * `operation` (technology `grpc`) for each gRPC method that a Spring
      gRPC service exposes or a Spring gRPC client requests (see
      `SdmapSpring.Grpc`), with `exposes` and `requests` links, unless the
      `grpc_java` analyzer already linked the method to it; and a gRPC
      service `component` per class with exposing methods, which
      represents the class's bean, or the class (`SdmapSdk.Grpc.services/4`);
      and the setup of gRPC that Spring gRPC builds (its server and
      channels, `SdmapSdk.Grpc.setup/4`)

  Contracts (`operation`, `channel`, `dataset`, `trigger`) carry the
  attribute `contract` of the specification (`SdmapSpec.Contract`); an
  operation that the artifact both serves and requests under the same
  namespace is one element. The namespace of the artifact's own HTTP
  operations is its application name (`spring.application.name`), and
  their paths start with the context path (`server.servlet.context-path`)
  and, for Spring MVC, the servlet path (`spring.mvc.servlet.path`), read
  with `SdmapSpringConfig.Values` by the specification's rules for
  configuration values: one operation per distinct name over the
  profiles, with the attribute `resolved_from`; no name, no namespace.
  A placeholder in an address that cannot be resolved stays as written,
  with the warning `unresolved_placeholder`.
    * `component` for each class with a stereotype (a bean), other than
      custom stereotype annotations, with a
      `represents` link to the class; attributes `framework` (`spring`)
      and `stereotypes`. The bean of a Spring Data repository also
      represents the classes with the code of its fragments
      (`SdmapSpring.Fragments`)

  New links: `injects` from a class to the classes whose beans are
  injected into it, with the beans at each field (`SdmapSpring.Injection`),
  `reads_config` from classes and methods to the keys they read, and
  `exposes` links of functional routes (see `SdmapSpring.Routes`) and
  `renders` from controller methods to templates whose view name appears
  as a string constant in the method (also in methods of beans that
  Spring XML declares as URL handlers). `renders` is a heuristic and its
  links carry the attribute `heuristic: true`.

  Enrichments: Spring classes (stereotypes, Spring Data repositories) and
  their handler, scheduled and `@Bean` methods get the layer `spring` and
  an attribute `spring` with their `stereotypes` or `roles`. The artifact
  gets an attribute `spring` with the number of bundled Spring `libraries`
  and of Spring `classes`, if either is not zero.

  Warning `no_own_spring_beans`: the artifact bundles Spring, but none of
  its own classes is a bean other than the application class and it
  declares no endpoint. Its code is then probably in bundled libraries,
  which are not analyzed; the warning names those of the artifact's own
  Maven group.

  ## Options

  `max_entries`, `max_entry_size`, `max_total_size` and `max_ratio`
  override the limits of `SdmapJavaArchive.Zip`.
  """

  @behaviour SdmapSdk.Analyzer

  alias SdmapJavaArchive.{ClassFile, Containers, Descriptor, Properties, Zip}
  alias SdmapSdk.{Analyzer.Contribution, Diagnostic, Element, Enrichment, Link, Parallel}
  alias SdmapSpec.Contract

  @path_variable "org.springframework.web.bind.annotation.PathVariable"
  @import_resource "org.springframework.context.annotation.ImportResource"
  @integers ~w(byte short int long java.lang.Byte java.lang.Short java.lang.Integer
               java.lang.Long java.math.BigInteger)
  @numbers ~w(float double java.lang.Float java.lang.Double java.math.BigDecimal)

  alias SdmapSpring.{
    Aop,
    Aspects,
    Authentication,
    Beans,
    Clients,
    CodeValues,
    Data,
    DataRest,
    Environment,
    Events,
    FileTriggers,
    Fragments,
    Grpc,
    GrpcBeans,
    HttpClients,
    HttpClientSetup,
    Injection,
    Java,
    JaxRs,
    Libraries,
    Messaging,
    MessagingSetup,
    Resources,
    Routes,
    SecurityRules,
    Startup,
    Views,
    War,
    Web,
    WebAspects
  }

  alias SdmapSpringConfig, as: Config
  alias SdmapSpringConfig.Values, as: ConfigValues
  alias SdmapSpringConfig.Yaml

  @limit_keys ~w(max_entries max_entry_size max_total_size max_ratio)
  # The steps of building one artifact, for the progress of the analyzer:
  # one after each analysis, so that the bar moves with the work.
  @steps 29

  @containers %{
    "org.springframework.http.ResponseEntity" => %{"holds" => "one"},
    "org.springframework.http.HttpEntity" => %{"holds" => "one"}
  }
  @schema_file ~r{(?:\A|/)schema(?:-[A-Za-z0-9_]+)?\.sql\z}

  @impl true
  def type, do: "spring"

  @impl true
  def sdk_version, do: "0.1.0"

  @impl true
  def requires, do: ["jar"]

  @impl true
  def provides,
    do: [
      "artifact.containers",
      "artifact.spring",
      "binds",
      "carries",
      "channel",
      "unit.spring",
      "unit.stored_as",
      "component",
      "config_property",
      "config_source",
      "dataset",
      "dataset.graph",
      "dataset.spring",
      "derives",
      "exposes",
      "handles",
      "implements",
      "injects",
      "intercepts",
      "listens",
      "maps:neo4j",
      "maps:sql",
      "function.spring",
      "function.steps",
      "operation",
      "publishes",
      "reads",
      "reads_config",
      "reads_resource",
      "renders",
      "represents",
      "requests",
      "requires",
      "template",
      "trigger",
      "writes"
    ]

  @doc """
  Reads the tables (`dataset`) found so far, which it enriches instead
  of creating them again, the entities (`class.jpa`, `maps`) and what
  gRPC analysis recorded (`class.grpc`, `method.grpc`, `exposes`,
  `requests`).
  """
  @impl true
  def reads,
    do: [
      "artifact",
      "calls",
      "unit",
      "unit.grpc",
      "unit.jpa",
      "component",
      "data_type",
      "dataset",
      "exposes:grpc",
      "library",
      "maps",
      "function",
      "function.grpc",
      "operation",
      "namespace",
      "requests:grpc",
      "resource_file"
    ]

  @doc """
  Applies if the `jar` analyzer found Spring: an artifact with a Spring Boot
  version, a bundled Spring library, or a class annotated with an
  annotation from `org.springframework` or JAX-RS (`javax.ws.rs`,
  `jakarta.ws.rs`).
  """
  @impl true
  def applies?(input) do
    Enum.any?(input.elements, fn
      %{type: "artifact", attributes: %{"spring_boot_version" => v}} when is_binary(v) ->
        true

      %{type: "library"} = library ->
        spring_library?(library)

      %{type: "unit", attributes: %{"annotations" => annotations}} ->
        spring_annotation?(annotations)

      _ ->
        false
    end)
  end

  defp spring_annotation?(annotations) when is_list(annotations),
    do:
      Enum.any?(annotations, fn
        %{"type" => "org.springframework." <> _} -> true
        %{"type" => type} when is_binary(type) -> JaxRs.annotation?(type)
        _ -> false
      end)

  defp spring_annotation?(_), do: false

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

  defp option_error(key, _value), do: [{"/" <> key, "is not an option of the spring analyzer"}]

  @impl true
  def analyze(input) do
    limits =
      Map.merge(
        Zip.default_limits(),
        Map.new(input.options, fn {k, v} -> {String.to_existing_atom(k), v} end)
      )

    artifacts =
      for e <- input.elements, e.type == "artifact", into: %{}, do: {e.source, e}

    sources = Enum.filter(input.sources, &(&1.type == "jar" and artifacts[&1.id] != nil))
    ids = Enum.map(sources, & &1.id)
    index = &Java.index(artifacts[&1], input.elements, ids)
    switches = bundling_switches(ids, artifacts, index, input, limits)
    imported = imported_beans(ids, index, input, limits)

    results =
      SdmapSdk.Analyzer.map_nested(input, sources, "sources", & &1.id, fn source, input ->
        step = &input.progress.(&1, @steps, "steps")
        step.(0)
        {own, others} = Enum.split_with(imported, &(elem(&1, 0) == source.id))

        java =
          %{index.(source.id) | switches: Map.get(switches, source.id, %{})}
          |> with_xml_beans(Enum.flat_map(own, &elem(&1, 1).beans))
          |> with_xml_beans(Enum.flat_map(others, &elem(&1, 1).beans))

        analyze_artifact(java, input.read, limits, input.links, input.elements, step)
      end)

    {elements, additions} = results |> Enum.flat_map(& &1.elements) |> elements(input.elements)

    {:ok,
     %Contribution{
       elements: elements,
       links:
         (Enum.flat_map(results, & &1.links) ++ heard_across(results))
         |> Enum.uniq_by(&Link.sort_key/1),
       enrichments:
         one_per_known_table(Enum.flat_map(results, & &1.enrichments)) ++
           additions ++ containers(input.elements),
       diagnostics:
         Enum.uniq(
           Enum.flat_map(results, & &1.diagnostics) ++
             Enum.flat_map(imported, &elem(&1, 1).diagnostics)
         )
     }}
  end

  defp containers(elements) do
    for {id, containers} <- Enum.sort(Containers.by_artifact(elements, @containers)),
        do: Enrichment.new(id, attributes: %{"containers" => containers})
  end

  # What the applications that bundle a source switch on (see
  # `Aspects.switches/3`), by the id of the source: of several applications,
  # the first by id that switches it on. An application bundles a source as
  # `SdmapSql.homes/2` says.
  defp bundling_switches(ids, artifacts, index, input, limits) do
    packaging = Enum.filter(input.elements, &(&1.type in ["artifact", "library"]))

    bundled =
      for id <- ids,
          {home, _namespace} <- SdmapSql.homes(artifacts[id], packaging),
          home.source != id and home.source in ids,
          do: {id, home.source}

    found =
      for host <- bundled |> Enum.map(&elem(&1, 1)) |> Enum.uniq(), into: %{} do
        {host, own_switches(index.(host), input.read, limits)}
      end

    bundled
    |> Enum.sort()
    |> Enum.group_by(&elem(&1, 0), &found[elem(&1, 1)])
    |> Map.new(fn {id, all} ->
      {id, Enum.reduce(all, &Map.merge(&2, &1, fn _switch, first, later -> first || later end))}
    end)
  end

  # The beans of the Spring XML files that the classes of each source name
  # with `@ImportResource` (`War.imported/5`), by the id of the source and
  # sorted by it. No source is read unless a class of the map has the
  # annotation.
  defp imported_beans(ids, index, input, limits) do
    if Enum.any?(input.elements, &imports_resource?/1) do
      for id <- Enum.sort(ids),
          found = imported(index.(id), input.read, limits),
          found != nil,
          do: {id, found}
    else
      []
    end
  end

  defp imports_resource?(%Element{type: "unit", attributes: %{"annotations" => annotations}})
       when is_list(annotations),
       do: Enum.any?(annotations, &(&1["type"] == @import_resource))

  defp imports_resource?(_element), do: false

  defp imported(java, read, limits) do
    loc = %{"source" => java.artifact.source, "item" => "artifact"}

    locations =
      for class <- Java.classes(java),
          a <- Java.find(java, Java.annotations(class), @import_resource),
          location <- Java.values(a, "value") ++ Java.values(a, "locations"),
          is_binary(location),
          uniq: true,
          do: String.trim(location)

    with [_ | _] <- locations,
         root when is_binary(root) <- classpath_root(java.artifact),
         {:ok, bytes} <- read.(java.artifact.source, "artifact"),
         {:ok, entries, _problems} <- zip_entries(bytes, limits, loc) do
      War.imported(bytes, entries, loc, locations, root)
    else
      _ -> nil
    end
  end

  # `java` with `beans` of Spring XML files behind those it has: by class,
  # and by id and name the class of the first bean by file and class.
  defp with_xml_beans(java, beans) do
    ids =
      for b <- Enum.sort_by(beans, &{&1.file, &1.class}),
          name <- List.wrap(b.id) ++ b.names,
          reduce: java.xml_ids do
        acc -> Map.put_new(acc, name, b.class)
      end

    by_class = Enum.group_by(beans, & &1.class)
    xml_beans = Map.merge(java.xml_beans, by_class, fn _class, a, b -> Enum.uniq(a ++ b) end)
    %{java | xml_beans: xml_beans, xml_ids: ids}
  end

  # The switches of an application by its own classes and configuration.
  defp own_switches(java, read, limits) do
    loc = %{"source" => java.artifact.source, "item" => "artifact"}

    with {:ok, bytes} <- read.(java.artifact.source, "artifact"),
         {:ok, entries, _problems} <- zip_entries(bytes, limits, loc) do
      archive = %{bytes: bytes, entries: entries, prefix: classpath_root(java.artifact), loc: loc}
      {files, _warnings} = files(archive)
      Aspects.switches(java, Java.classes(java), ConfigValues.read(files))
    else
      {:error, %Diagnostic{}} -> %{}
    end
  end

  # Modules of one application, and the `neo4j` analyzer, may each know a
  # part of its graph database, and each module names the start of the
  # application, the channels of its events and the tables that its schema
  # files create.
  defp elements(all, known) do
    {starts, all} = Enum.split_with(all, &shared?/1)
    {graph, others} = Enum.split_with(all, &neo4j?/1)
    known = for e <- known, neo4j?(e), into: %{}, do: {e.id, e}
    {graph, enrichments} = SdmapCypher.Contracts.split(graph, known)
    others = one_per_table(others)
    {others ++ Enum.uniq_by(starts, & &1.id) ++ graph, enrichments}
  end

  # The schema files of several artifacts of one application may create
  # the same table: one dataset stays for it, that of the first schema
  # file, with the schema files of all.
  defp one_per_table(elements) do
    {tables, others} = Enum.split_with(elements, &schema_files?(&1, "sql"))

    merged =
      for {_id, same} <- tables |> Enum.group_by(& &1.id) |> Enum.sort() do
        [first | _] = Enum.sort_by(same, &{&1.attributes["sql"]["schema_file"], &1.attributes})
        put_in(first.attributes["sql"]["schema_files"], schema_files(same, "sql"))
      end

    others ++ merged
  end

  # And one enrichment for a table that another analyzer found.
  defp one_per_known_table(enrichments) do
    {tables, others} = Enum.split_with(enrichments, &schema_files?(&1, "spring"))

    merged =
      for {id, same} <- tables |> Enum.group_by(& &1.element) |> Enum.sort() do
        files = %{"schema_files" => schema_files(same, "spring")}
        Enrichment.new(id, attributes: %{"spring" => files})
      end

    others ++ merged
  end

  defp schema_files?(item, key), do: match?(%{"schema_files" => _}, item.attributes[key])

  defp schema_files(items, key),
    do: items |> Enum.flat_map(& &1.attributes[key]["schema_files"]) |> Enum.uniq() |> Enum.sort()

  defp neo4j?(%{attributes: %{"contract" => %{"technology" => "neo4j"}}}), do: true
  defp neo4j?(_element), do: false

  defp shared?(%{attributes: %{"contract" => %{"technology" => technology}}}),
    do: technology in ["startup", "spring_event"]

  defp shared?(_element), do: false

  # The listeners of one source hear what another source of their
  # application publishes: an event of their class or of a class below it,
  # and as a heuristic one published as a declared type above it.
  defp heard_across(results) do
    facts = for %{events: %{} = facts} <- results, do: facts

    for t <- facts,
        s <- facts,
        s.source != t.source,
        {namespace, channel, event, supers, open?} <- t.published,
        namespace in s.namespaces,
        {method, class, attributes, above} <- s.listeners,
        sure <- [Events.heard?(class, supers)],
        sure or (open? and event in above) do
      heuristic = if sure, do: %{}, else: %{"heuristic" => true}
      Link.new("listens", method, channel, Map.merge(attributes, heuristic))
    end
  end

  defp analyze_artifact(java, read, limits, links, elements, step) do
    source = java.artifact.source
    loc = %{"source" => source, "item" => "artifact"}

    with {:ok, bytes} <- read.(source, "artifact"),
         {:ok, entries, _problems} <- zip_entries(bytes, limits, loc) do
      prefix = classpath_root(java.artifact)

      archive = %{
        bytes: bytes,
        entries: entries,
        by_name: entries |> Enum.reverse() |> Map.new(&{&1.name, &1}),
        classes: class_entries(bytes, entries, prefix),
        prefix: prefix,
        loc: loc,
        links: links,
        elements: elements,
        step: step
      }

      build(java, archive)
    else
      {:error, %Diagnostic{} = d} -> %{elements: [], links: [], enrichments: [], diagnostics: [d]}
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

  defp classpath_root(artifact) do
    case artifact.attributes["layout"] do
      "spring-boot" -> "BOOT-INF/classes/"
      "war" -> "WEB-INF/classes/"
      "ear" -> nil
      _ -> ""
    end
  end

  ## Building

  defp build(java, archive) do
    {java, views, war_filters, war_warnings} = with_war(java, archive)
    {files, file_warnings} = files(archive)
    values = ConfigValues.read(files)
    views = views ++ thymeleaf_views(values)
    templates = for f <- files, template?(f, views), do: template(java, f, views)
    # The `jar` analyzer records every file as a resource file; a template
    # represents its file. The resource files here only name those that
    # code reads.
    resources = for f <- files, not template?(f, views), do: resource(java, f)
    template_files = template_files(java, templates)
    archive.step.(1)

    homes = SdmapSql.homes(java.artifact, archive.elements)
    {tables, table_warnings} = tables(java, files, homes)
    found = for e <- archive.elements, e.type == "dataset", into: MapSet.new(), do: e.id
    {known_tables, tables} = Enum.split_with(tables, &MapSet.member?(found, &1.id))
    archive.step.(2)

    classes = Java.classes(java)

    # The longest steps depend only on what is known by now, so they run
    # beside the others; each result is taken where the step used to run.
    data_task =
      Parallel.async(fn ->
        Data.analyze(
          java,
          classes,
          tables,
          archive.links,
          &class_bytes(archive, &1),
          archive.elements,
          named_queries_file(archive)
        )
      end)

    clients_task =
      Parallel.async(fn ->
        HttpClients.requests(java, classes, &class_bytes(archive, &1), values, archive.links)
      end)

    {routes, route_warnings} = routes(java, archive, classes)
    served = endpoints(java, classes, routes, deployments(values))
    endpoints = Enum.map(served, fn {element, links, _info} -> {element, links} end)
    archive.step.(3)
    {jobs, job_links} = jobs(java, classes)
    startup = Startup.analyze(java, classes, homes)
    injects = Injection.injects(java, classes)
    archive.step.(4)
    {renders, render_warnings} = renders(java, archive, classes, templates)
    archive.step.(5)
    {components, represents} = components(java, classes)

    grpc_task =
      Parallel.async(fn ->
        grpc(java, classes, values, archive, Map.new(components, &{&1.id, &1}), represents)
      end)

    archive.step.(6)

    receivers = MessagingSetup.send_receivers(java, classes, &class_bytes(archive, &1))
    archive.step.(7)

    {kafka_templates, unresolved_templates} =
      MessagingSetup.templates(java, classes, &class_bytes(archive, &1), values, receivers != %{})

    archive.step.(8)

    {factories, unresolved_factories} =
      MessagingSetup.factories(java, classes, &class_bytes(archive, &1))

    archive.step.(9)

    {rabbit_factories, unresolved_rabbit} =
      MessagingSetup.rabbit_factories(java, classes, &class_bytes(archive, &1))

    archive.step.(10)

    {rabbit_templates, unresolved_rabbit_templates} =
      MessagingSetup.rabbit_templates(java, classes, &class_bytes(archive, &1))

    archive.step.(11)

    callers = CodeValues.callers_of(archive.links)
    code = CodeValues.context(java, &class_bytes(archive, &1), callers)
    {unresolved_sends, senders} = senders(java, classes, code)

    {channels, listens, channel_problems} =
      channels(
        java,
        classes,
        values,
        senders,
        publish_templates(
          java,
          [{"kafka", kafka_templates}, {"rabbitmq", rabbit_templates}],
          receivers,
          senders
        )
      )

    archive.step.(12)

    {events, event_links, event_warnings, event_facts} = events(java, classes, archive, callers)

    archive.step.(13)

    {clients, client_problems, unresolved_urls} = Parallel.await(clients_task)

    archive.step.(14)

    {bean_clients, unresolved_interceptors} =
      HttpClientSetup.clients(java, classes, &class_bytes(archive, &1))

    archive.step.(15)

    {feign_clients, unresolved_feign} =
      HttpClientSetup.feign_clients(java, classes, &class_bytes(archive, &1), values)

    archive.step.(16)

    http_clients = bean_clients ++ feign_clients

    clients = Enum.map(clients, &with_clients(&1, java, http_clients))

    file_access = Resources.analyze(java, classes, code, resources, values)
    archive.step.(17)
    file_triggers = FileTriggers.analyze(java, classes, code, files, values)
    archive.step.(18)

    {remotes, requests} = remotes(java, classes, clients, feign_clients)
    problems = client_problems ++ channel_problems
    unresolved = for {class, text, {:unresolved, _}} <- problems, uniq: true, do: {class, text}

    environment =
      Environment.requirements(java, classes, values, unresolved, &class_bytes(archive, &1))

    {properties, config_links} = config(java, classes, files, environment)

    {sources, source_links} =
      Environment.contracts(java, environment, values, Map.new(properties, &{&1.key, &1}))

    archive.step.(19)

    data = Parallel.await(data_task)

    archive.step.(20)

    security =
      SecurityRules.analyze(
        java,
        classes,
        &class_bytes(archive, &1),
        Enum.map(served, &elem(&1, 2))
      )

    archive.step.(21)

    aspects = Aspects.analyze(java, classes, values, security.targets)
    archive.step.(22)
    aop = Aop.analyze(java, classes, &class_bytes(archive, &1), files, values)
    archive.step.(23)

    web_aspects =
      WebAspects.analyze(
        java,
        classes,
        &class_bytes(archive, &1),
        Enum.map(served, &elem(&1, 2)),
        war_filters
      )

    archive.step.(24)

    {grpc_elements, grpc_links} = Parallel.await(grpc_task)

    archive.step.(25)

    # Each setup sees the components of those before it, so that the
    # shared setup components are created once.
    {http_elements, http_links} =
      http_setup(
        java,
        http_clients,
        Map.new(components ++ grpc_elements, &{&1.id, &1}),
        archive.links ++ represents
      )

    archive.step.(26)

    {kafka_elements, kafka_links} =
      messaging_setup(
        java,
        classes,
        {"kafka", {"kafka", "Kafka"}},
        {kafka_templates, factories},
        Map.new(components ++ grpc_elements ++ http_elements, &{&1.id, &1}),
        archive.links ++ represents
      )

    archive.step.(27)

    {amqp_elements, amqp_links} =
      messaging_setup(
        java,
        classes,
        {"rabbitmq", {"amqp", "AMQP"}},
        {rabbit_templates, rabbit_factories},
        Map.new(components ++ grpc_elements ++ http_elements ++ kafka_elements, &{&1.id, &1}),
        archive.links ++ represents
      )

    archive.step.(28)

    result = %{
      events: event_facts,
      elements:
        templates ++
          tables ++
          merge_contracts(Enum.map(endpoints, &elem(&1, 0)) ++ remotes) ++
          jobs ++
          startup.elements ++
          properties ++
          components ++
          channels ++
          events ++
          sources ++
          data.elements ++
          grpc_elements ++
          http_elements ++
          kafka_elements ++
          amqp_elements ++
          file_access.elements ++
          file_triggers.elements ++ aspects.elements,
      links:
        Enum.flat_map(endpoints, &elem(&1, 1)) ++
          with_beans(job_links ++ startup.links ++ listens ++ file_triggers.links, java) ++
          Authentication.links(java, classes, archive.elements, archive.links) ++
          config_links ++
          injects ++
          renders ++
          represents ++
          template_files ++
          Fragments.links(java, components, archive.links) ++
          event_links ++
          requests ++
          source_links ++
          data.links ++
          grpc_links ++
          http_links ++
          kafka_links ++
          amqp_links ++
          file_access.links ++
          aspects.links ++ aop.links ++ web_aspects.links,
      enrichments:
        enrichments(java, classes, endpoints, requests, listens ++ event_links, archive) ++
          summary_enrichment(java, classes) ++
          Enum.map(known_tables, &table_enrichment/1) ++ data.enrichments ++ aop.enrichments,
      diagnostics:
        file_warnings ++
          table_warnings ++
          render_warnings ++
          route_warnings ++
          summary_warnings(java, classes, endpoints) ++
          config_warnings(java, files) ++
          placeholder_warnings(java, problems) ++
          url_warnings(java, unresolved_urls) ++
          channel_warnings(java, unresolved_sends) ++
          interceptor_warnings(
            java,
            unresolved_interceptors ++
              unresolved_feign ++
              unresolved_templates ++
              unresolved_factories ++
              unresolved_rabbit ++ unresolved_rabbit_templates
          ) ++
          event_warnings ++
          war_warnings ++
          data.diagnostics ++
          aspects.diagnostics ++
          aop.diagnostics ++
          security.diagnostics ++ web_aspects.diagnostics
    }

    archive.step.(29)
    result
  end

  # A WAR's servlet prefix and XML beans, from web.xml and the Spring XML
  # files it names, in front of the beans that `java` has.
  defp with_war(java, %{prefix: "WEB-INF/classes/"} = archive) do
    war = War.read(archive.bytes, archive.entries, archive.loc)

    own = with_xml_beans(%{java | xml_beans: %{}, xml_ids: %{}}, war.beans)

    java = %{
      java
      | xml_beans: Map.merge(own.xml_beans, java.xml_beans, fn _c, a, b -> Enum.uniq(a ++ b) end),
        xml_ids: Map.merge(java.xml_ids, own.xml_ids),
        prefix: war.prefix
    }

    {java, war.views, war.filters, war.diagnostics}
  end

  defp with_war(java, _archive), do: {java, [], [], []}

  ## What the artifact shows of Spring

  @max_candidates 10

  # Spring libraries bundled with the artifact: Maven group
  # `org.springframework` or below, or, without coordinates, a file name
  # starting with `spring-`.
  defp spring_libraries(java) do
    for e <- Map.values(java.by_id),
        e.type == "library",
        e.parent == java.artifact.id,
        e.attributes["bundled"] != false,
        spring_library?(e),
        do: e
  end

  defp spring_library?(%{attributes: %{"group" => group}}),
    do: group == "org.springframework" or String.starts_with?(group, "org.springframework.")

  defp spring_library?(library),
    do:
      library.attributes
      |> Map.get("path", "")
      |> Path.basename()
      |> String.starts_with?("spring-")

  defp summary_enrichment(java, classes) do
    libraries = length(spring_libraries(java))
    spring_classes = Enum.count(classes, &(Beans.stereotypes(java, &1) != []))

    if libraries == 0 and spring_classes == 0 do
      []
    else
      [
        Enrichment.new(java.artifact.id,
          attributes: %{"spring" => %{"libraries" => libraries, "classes" => spring_classes}}
        )
      ]
    end
  end

  # Spring is bundled, but none of the artifact's own classes is a bean
  # other than the application class, and it declares no endpoint: its code
  # is most likely in bundled libraries, which are not analyzed.
  defp summary_warnings(java, classes, endpoints) do
    own_beans? =
      Enum.any?(classes, fn c -> Beans.stereotypes(java, c) -- ["application"] != [] end)

    spring = spring_libraries(java)

    if spring == [] or own_beans? or endpoints != [] do
      []
    else
      [
        Diagnostic.warning(
          :no_own_spring_beans,
          no_beans_message(length(spring), candidates(java)),
          %{"source" => java.artifact.source, "item" => "artifact"}
        )
      ]
    end
  end

  # Bundled libraries of the artifact's own Maven group, by key.
  defp candidates(java) do
    case java.artifact.attributes["group"] do
      nil ->
        []

      group ->
        for e <- Map.values(java.by_id),
            e.type == "library",
            e.parent == java.artifact.id,
            e.attributes["bundled"] != false,
            e.attributes["group"] == group,
            do: e
    end
    |> Enum.sort_by(& &1.key)
    |> Enum.map(& &1.name)
  end

  defp no_beans_message(count, candidates) do
    base =
      "the artifact bundles #{count} Spring libraries, but none of its own classes is a " <>
        "Spring bean other than the application class; its code is probably in bundled " <>
        "libraries, which are not analyzed"

    case candidates do
      [] ->
        base

      list ->
        {shown, rest} = Enum.split(list, @max_candidates)
        more = if rest == [], do: "", else: " and #{length(rest)} more"
        base <> " (of its own group: " <> Enum.join(shown, ", ") <> more <> ")"
    end
  end

  # The files below the classpath root, without class files and Maven
  # metadata, each with its path relative to the root and its content. In
  # a WAR also the files of the web application outside `WEB-INF/classes/`
  # and `WEB-INF/lib/`, with `/` and their path in the WAR.
  defp files(archive) do
    found =
      for e <- archive.entries,
          path = file_path(e.name, archive.prefix),
          path != nil do
        case Zip.read(archive.bytes, e) do
          {:ok, content} ->
            {:ok, %{path: path, entry: e.name, content: content}}

          {:error, reason} ->
            {:error, warning(:skipped_entry, "skipped an entry: #{reason}", archive, e.name)}
        end
      end

    {for({:ok, f} <- found, do: f), for({:error, d} <- found, do: d)}
  end

  # An EAR holds its files in its modules.
  defp file_path(_name, nil), do: nil

  defp file_path(name, prefix) do
    path = String.replace_prefix(name, prefix, "")

    cond do
      String.starts_with?(name, prefix) and own_file?(path, prefix) -> path
      prefix == "WEB-INF/classes/" and web_file?(name) -> "/" <> name
      true -> nil
    end
  end

  defp web_file?(name) do
    not String.starts_with?(name, ["WEB-INF/classes/", "WEB-INF/lib/", "META-INF/"]) and
      not String.ends_with?(name, ".class")
  end

  defp own_file?(path, prefix) do
    not String.ends_with?(path, ".class") and
      not String.starts_with?(path, "META-INF/maven/") and
      path != "META-INF/MANIFEST.MF" and
      (prefix != "" or not String.starts_with?(path, ["BOOT-INF/", "WEB-INF/"]))
  end

  defp warning(code, message, archive, entry),
    do: Diagnostic.warning(code, message, Map.put(archive.loc, "entry", entry))

  defp file_attributes(f) do
    compact(%{
      "path" => f.entry,
      "size" => byte_size(f.content),
      "sha256" => SdmapSpec.Id.digest(f.content),
      "media_type" => SdmapFiles.media_type(f.path)
    })
  end

  @jsp [".jsp", ".jspx", ".jspf"]

  defp template?(f, views) do
    String.starts_with?(f.path, "templates/") or
      (String.starts_with?(f.path, "/") and String.downcase(Path.extname(f.path)) in @jsp) or
      Enum.any?(views, &(&1[:thymeleaf] == true and view_of(f.path, &1) != nil))
  end

  # The folders and suffixes of Thymeleaf's templates other than
  # `templates/`, from `spring.thymeleaf.prefix` and `.suffix` in any
  # profile; a prefix outside the artifact (`file:`, a URL) has none here.
  defp thymeleaf_views(values) do
    suffixes =
      case ConfigValues.value(values, "spring.thymeleaf.suffix") do
        [] -> [".html"]
        candidates -> Enum.map(candidates, &String.trim(&1.value))
      end

    for c <- ConfigValues.value(values, "spring.thymeleaf.prefix"),
        prefix = c.value |> String.trim() |> String.replace(~r/\Aclasspath\*?:/, ""),
        not String.contains?(prefix, [":", ".."]),
        prefix = String.trim_leading(prefix, "/"),
        prefix not in ["", "templates/"],
        suffix <- suffixes,
        uniq: true,
        do: %{prefix: prefix, suffix: suffix, thymeleaf: true}
  end

  defp template(java, f, views) do
    view = view_name(f.path, views)

    Element.new("template", java.artifact.source, f.path,
      name: view || f.path,
      parent: java.artifact.id,
      layers: ["templates"],
      attributes: compact(Map.put(file_attributes(f), "view_name", view))
    )
  end

  # Below `templates/` the path without folder and extension; a JSP's
  # view name comes from the first view resolver whose prefix and suffix
  # it has.
  defp view_name("templates/" <> path, _views), do: Path.rootname(path)

  defp view_name(path, views), do: Enum.find_value(views, &view_of(path, &1))

  # A JSP resolver's prefix is a path in the WAR, Thymeleaf's one below
  # the classpath root.
  defp view_of(path, %{prefix: prefix, suffix: suffix} = view) do
    prefix =
      if view[:thymeleaf] == true, do: prefix, else: "/" <> String.trim_leading(prefix, "/")

    if String.starts_with?(path, prefix) and String.ends_with?(path, suffix) and
         byte_size(path) > byte_size(prefix) + byte_size(suffix) do
      binary_part(
        path,
        byte_size(prefix),
        byte_size(path) - byte_size(prefix) - byte_size(suffix)
      )
    end
  end

  # Each template represents the resource file it is read from, which the
  # `jar` analyzer recorded with the same key.
  defp template_files(java, templates) do
    for t <- templates,
        file = Element.new("resource_file", t.source, t.key).id,
        Map.has_key?(java.by_id, file),
        do: Link.new("represents", t.id, file)
  end

  defp resource(java, f) do
    Element.new("resource_file", java.artifact.source, f.path,
      name: f.path,
      parent: java.artifact.id,
      layers: ["resources"],
      attributes: file_attributes(f)
    )
  end

  ## Database tables

  # The tables of a module belong to the applications that bundle it
  # (`SdmapSql.homes/2`), as the tables of its entities do.
  defp tables(java, files, homes) do
    found =
      for f <- files, Regex.match?(@schema_file, f.path), table <- SdmapSql.tables(f.content) do
        qualified = if table.schema, do: table.schema <> "." <> table.name, else: table.name
        {f, qualified, table}
      end

    # The same table created twice in one file keeps its first definition.
    {unique, dups} =
      found
      |> Enum.group_by(fn {f, q, _} -> {f.path, q} end)
      |> Enum.sort()
      |> Enum.map(fn {_, [first | rest]} -> {first, rest} end)
      |> Enum.unzip()

    warnings =
      for {f, q, _} <- List.flatten(dups) do
        Diagnostic.warning(:duplicate_table, "the table #{q} is created more than once", %{
          "source" => java.artifact.source,
          "item" => "artifact",
          "entry" => f.entry
        })
      end

    # One dataset per table: schema files for several platforms
    # (`schema-h2.sql`, `schema-mysql.sql`) create the same table, and the
    # first of them by path describes it.
    elements =
      for {address, defs} <-
            unique |> Enum.group_by(fn {_f, q, _t} -> String.downcase(q) end) |> Enum.sort(),
          home <- homes,
          do: table(home, address, Enum.sort_by(defs, &elem(&1, 0).path))

    {elements, Enum.uniq(warnings)}
  end

  defp table({home, ns}, address, [{f, _q, t} | _] = defs) do
    Element.new("dataset", home.source, Contract.key("sql", ns, address),
      name: t.name,
      parent: home.id,
      layers: ["database"],
      attributes: %{
        "contract" => Contract.attribute("data", "sql", ns, address),
        "shape" => "table",
        "sql" =>
          compact(%{
            "schema_files" => defs |> Enum.map(&elem(&1, 0).entry) |> Enum.uniq() |> Enum.sort(),
            "schema_file" => f.entry,
            "schema" => t.schema,
            "columns" => Enum.map(t.columns, &%{"name" => &1.name, "type" => &1.type}),
            "primary_key" => t.primary_key,
            "references" => t.references
          })
      }
    )
  end

  # A table that another analyzer (such as `flyway`) already found keeps
  # its element; the schema files that create it are added.
  defp table_enrichment(table),
    do:
      Enrichment.new(table.id,
        attributes: %{"spring" => %{"schema_files" => table.attributes["sql"]["schema_files"]}}
      )

  ## Endpoints

  # Endpoints of request mappings, and of functional routes, whose
  # `exposes` links are heuristic; for each deployment. Each with what
  # `SdmapSpring.WebAspects` needs to know of how it is served.
  defp endpoints(java, classes, routes, deployments) do
    rest? = DataRest.applies?(java, classes, spring_libraries(java))
    Enum.flat_map(deployments, &deployed_endpoints(java, classes, routes, &1, rest?))
  end

  defp deployed_endpoints(java, classes, routes, deployment, rest?) do
    java = %{java | prefix: Web.join(java.prefix, deployment.servlet_path)}
    dispatcher = java.prefix

    mapped =
      for ep <- Web.endpoints(java, classes), into: %{} do
        {{ep.http_method, ep.path}, {ep, Enum.map(ep.handlers, &{&1, on_beans(ep.beans[&1.id])})}}
      end

    # Spring Data REST's endpoints, served by Spring MVC.
    rest = if rest?, do: DataRest.endpoints(java, classes, deployment.rest_path), else: []
    mapped = Enum.reduce(rest, mapped, &add_rest_endpoint(&1, &2, java.prefix))

    routed =
      for {http, path, handler} <- routes,
          reduce: mapped do
        acc ->
          path = Web.join(java.prefix, path)
          ep = %{http_method: http, path: path, produces: [], consumes: []}

          Map.update(acc, {http, path}, {ep, [{handler, %{"heuristic" => true}}]}, fn {ep, hs} ->
            {ep, hs ++ [{handler, %{"heuristic" => true}}]}
          end)
      end

    routed
    |> Enum.sort_by(fn {{http, path}, _} -> {path, http} end)
    |> Enum.map(fn {_, {ep, handlers}} ->
      path = ep.path
      ep = %{ep | path: Web.join(deployment.context_path, ep.path)}
      {element, links} = endpoint(java, ep, handlers, served_by(deployment, ep))
      methods = Enum.map(handlers, &elem(&1, 0))

      info = %{
        operation: element,
        path: path,
        dispatcher: dispatcher,
        handlers: methods,
        mvc?: Enum.any?(methods, &(not jax_rs?(java, &1)))
      }

      {element, links, info}
    end)
  end

  # The deployment of an endpoint, with where Spring Data REST's base path
  # came from for its endpoints.
  defp served_by(deployment, %{rest: true}),
    do: %{deployment | resolved_from: deployment.resolved_from ++ deployment.rest_from}

  defp served_by(deployment, _ep), do: deployment

  defp add_rest_endpoint({http, path, handler}, acc, prefix) do
    path = Web.join(prefix, path)
    ep = %{http_method: http, path: path, produces: [], consumes: [], rest: true}

    Map.update(acc, {http, path}, {ep, [{handler, %{}}]}, fn {ep, hs} ->
      {ep, hs ++ [{handler, %{}}]}
    end)
  end

  defp jax_rs?(java, method) do
    class = java.by_id[method.parent]

    Enum.any?(Java.annotations(method) ++ if(class, do: Java.annotations(class), else: []), fn
      %{"type" => type} when is_binary(type) -> JaxRs.annotation?(type)
      _ -> false
    end)
  end

  # How the artifact is deployed, for each profile: the namespace of its
  # own endpoints, its application name (`spring.application.name`); the
  # servlet context path (`server.servlet.context-path`) before all of
  # its paths, and the path of Spring MVC's dispatcher servlet
  # (`spring.mvc.servlet.path`) before the paths of Spring MVC; with
  # where they came from. One per distinct deployment, `default` first.
  defp deployments(values) do
    for profile <- ConfigValues.profiles(values) do
      {namespace, ns_sources} = profile_value(values, profile, "${spring.application.name}")

      {context, context_sources} =
        profile_value(values, profile, "${server.servlet.context-path:}")

      {servlet, servlet_sources} = profile_value(values, profile, "${spring.mvc.servlet.path:}")
      {rest, rest_sources} = profile_value(values, profile, "${spring.data.rest.base-path:}")

      %{
        namespace: Contract.namespace(namespace),
        context_path: context || "",
        servlet_path: servlet || "",
        rest_path: rest || "",
        resolved_from:
          resolved_from("namespace", ns_sources) ++
            resolved_from("address", context_sources ++ servlet_sources),
        rest_from: resolved_from("address", rest_sources)
      }
    end
    |> Enum.uniq_by(&{&1.namespace, &1.context_path, &1.servlet_path, &1.rest_path})
  end

  defp profile_value(values, profile, text) do
    case ConfigValues.resolve_profile(values, profile, text) do
      {:ok, value, sources} -> {String.trim(value), sources}
      {:error, _} -> {nil, []}
    end
  end

  defp resolved_from(part, sources) do
    for s <- sources,
        do: %{"part" => part, "key" => s.key, "file" => s.file, "profile" => s.profile}
  end

  defp sorted_resolved_from([]), do: nil

  defp sorted_resolved_from(list),
    do: list |> Enum.uniq() |> Enum.sort_by(&{&1["part"], &1["key"], &1["file"], &1["profile"]})

  # The path variables of an endpoint in the order of the `{}` of its
  # address, typed by the `@PathVariable` parameters of its handlers
  # (`text` where they differ or none says); `nil` where the names do
  # not line up with the address.
  defp path_variables(path, address, handlers) do
    names =
      for [_, name] <- Regex.scan(~r/(?<!\$)\{([A-Za-z_][A-Za-z0-9_]*)(?::[^}]*)?\}/, path),
          do: name

    if names != [] and length(names) == length(String.split(address, "{}")) - 1,
      do: Enum.map(names, &%{"name" => &1, "type" => handlers_type(handlers, &1)})
  end

  defp handlers_type(handlers, name) do
    case handlers |> Enum.map(fn {h, _} -> variable_type(h, name) end) |> Enum.uniq() do
      [type] -> type
      _ -> "text"
    end
  end

  defp variable_type(method, name) do
    a = method.attributes
    annotations = a["parameter_annotations"] || []
    names = a["parameter_names"] || []

    (a["parameters"] || [])
    |> Enum.with_index()
    |> Enum.find_value("text", fn {type, i} ->
      with %{"values" => values} <-
             Enum.find(Enum.at(annotations, i) || [], &(&1["type"] == @path_variable)),
           ^name <- values["value"] || values["name"] || Enum.at(names, i) do
        java_type(type)
      else
        _ -> nil
      end
    end)
  end

  defp java_type(type) when type in @integers, do: "integer"
  defp java_type(type) when type in @numbers, do: "number"
  defp java_type(type) when type in ["boolean", "java.lang.Boolean"], do: "boolean"
  defp java_type("java.util.UUID"), do: "uuid"
  defp java_type(_type), do: "text"

  defp endpoint(java, ep, handlers, %{namespace: namespace} = deployment) do
    address = Contract.http_address(ep.http_method, ep.path)

    element =
      Element.new("operation", java.artifact.source, Contract.key("http", namespace, address),
        name: ep.http_method <> " " <> ep.path,
        parent: java.artifact.id,
        layers: ["spring"],
        attributes:
          compact(%{
            "contract" => Contract.attribute("call", "http", namespace, address),
            "resolved_from" => sorted_resolved_from(deployment.resolved_from),
            "shown_in" => "HTTP API",
            "http" =>
              compact(%{
                "method" => ep.http_method,
                "path" => ep.path,
                "produces" => ep.produces,
                "consumes" => ep.consumes,
                "variables" => path_variables(ep.path, address, handlers)
              })
          })
      )

    links =
      handlers
      |> Enum.uniq_by(fn {h, _} -> h.id end)
      |> Enum.map(fn {h, attrs} -> Link.new("exposes", h.id, element.id, attrs) end)

    {element, links}
  end

  ## Functional routes

  defp routes(java, archive, classes) do
    results =
      for class <- classes,
          routers = Enum.filter(Java.methods(java, class), &Routes.router?/1),
          routers != [] do
        entry = archive.prefix <> String.replace(class.key, ".", "/") <> ".class"

        case parse_class(archive, entry) do
          {:ok, parsed} ->
            {:ok,
             for(
               m <- routers,
               p <- parsed.methods,
               "#{class.key}##{p.name}#{p.descriptor}" == m.key,
               route <- Routes.routes(java, m, p),
               do: route
             )}

          {:error, reason} ->
            {:error,
             warning(:invalid_class_file, "skipped a class file: #{reason}", archive, entry)}
        end
      end

    {for({:ok, routes} <- results, r <- routes, do: r), for({:error, d} <- results, do: d)}
  end

  ## Messaging

  # The technology of each messaging system, and the member of its
  # attribute that names the channel.
  @channel_technologies %{
    "kafka" => {"kafka", "topic"},
    "rabbitmq" => {"amqp", "queue"},
    "jms" => {"jms", "destination"}
  }

  # The sends whose channel the code does not say, and the others.
  defp senders(java, classes, code) do
    java |> Messaging.senders(classes, code) |> Enum.split_with(&(&1.channel == :unresolved))
  end

  # Channels that methods listen on or send to: one per distinct channel
  # and namespace over the profiles. The namespace of a Kafka topic is its
  # cluster (see `kafka_cluster/2`).
  defp channels(java, classes, values, senders, publish_templates) do
    uses =
      for(
        {system, channel, m} <- Messaging.listeners(java, classes),
        do: {system, channel, m, "listens", false, nil}
      ) ++
        for s <- senders, do: {s.system, s.channel, s.method, "publishes", s.heuristic, s.line}

    class_of = Map.new(classes, &{&1.key, &1})

    found =
      for {system, text, m, link, heuristic, line} <- uses,
          profile <- ConfigValues.profiles(values),
          uniq: true do
        {address, sources, problem} = channel_address(values, profile, text)
        {namespace, ns_sources} = channel_namespace(values, profile, system)
        class = class_of[m.key |> String.split("#") |> hd()]

        %{
          key: {system, namespace, address},
          from: resolved_from("address", sources) ++ resolved_from("namespace", ns_sources),
          link: {link, m, heuristic, line},
          problem: problem && {class, text, problem}
        }
      end

    groups = Enum.group_by(found, & &1.key)

    elements =
      Map.new(groups, fn {{system, namespace, address} = key, group} ->
        {technology, member} = Map.fetch!(@channel_technologies, system)

        {key,
         Element.new(
           "channel",
           java.artifact.source,
           Contract.key(technology, namespace, address),
           name: address,
           parent: java.artifact.id,
           layers: ["messaging"],
           attributes:
             compact(%{
               "contract" => Contract.attribute("message", technology, namespace, address),
               "resolved_from" => group |> Enum.flat_map(& &1.from) |> sorted_resolved_from(),
               technology => %{member => address}
             })
         )}
      end)

    links =
      for {key, group} <- groups,
          {type, m, heuristic, lines} <-
            group |> Enum.map(& &1.link) |> Enum.uniq() |> merge_heuristic(),
          do:
            Link.new(
              type,
              m.id,
              elements[key].id,
              heuristic
              |> use_attributes(lines)
              |> with_templates(java, type, m, lines, publish_templates)
            )

    problems = for %{problem: {class, _, _} = p} <- found, class != nil, uniq: true, do: p
    {elements |> Map.values() |> Enum.sort_by(& &1.key), links, problems}
  end

  ## Application events

  # A channel (technology `spring_event`) per event class that a method
  # publishes or listens to, in the namespace of each application that the
  # artifact belongs to (`SdmapSql.homes/2`), as an element of that
  # application: a module and the application that bundles it meet there.
  # A listener listens on the channel of its event class and of every
  # published event class below it (`Events.heard?/2`: one of every event
  # also on those of payloads), and as a heuristic on the channel of
  # every class above that is published as a declared type.
  # `heard_across/1` does the same between the sources, with the last part
  # of the result.
  defp events(java, classes, archive, callers) do
    {read, elements} = {&class_bytes(archive, &1), archive.elements}
    {deciding, undecided} = Events.deciding_listeners(java, classes, read)
    listeners = Events.listeners(java, classes) ++ deciding
    {publishers, unresolved} = Events.publishers(java, classes, read, callers)
    lifecycle = Events.lifecycle(java, classes, listeners)

    published = (publishers ++ lifecycle) |> Enum.map(& &1.event) |> Enum.uniq()

    supers =
      published
      |> Map.new(&{&1, Events.super_types(java, &1)})
      |> Events.with_libraries(java, listeners, &Libraries.above(archive, &1))

    listened =
      for l <- listeners,
          by <- [Events.hearing(l)],
          event <- [
            l.event | for(e <- published, Events.heard?(by, Map.fetch!(supers, e)), do: e)
          ],
          uniq: true,
          do: {event, l}

    listened =
      Enum.uniq_by(listened ++ below(java, listeners, publishers), fn {event, l} ->
        {event, l.method.id}
      end)

    publishers = publishers ++ Enum.filter(lifecycle, &List.keymember?(listened, &1.event, 0))

    {channels, listens, publishes} = event_links(java, listened, publishers, elements)

    warnings =
      for(m <- undecided, do: undecided_warning(java, m)) ++
        for {m, line} <- unresolved do
          at = if line, do: " (line #{line})", else: ""

          Diagnostic.warning(
            :unresolved_event_type,
            "#{m.key}: publishes an event whose class is not known#{at}",
            %{"source" => java.artifact.source, "item" => "artifact", "element" => m.id}
          )
        end

    used = MapSet.new(listens ++ publishes, & &1.to)
    elements = for {_key, channel} <- channels, channel.id in used, do: channel
    facts = event_facts(java, channels, publishes, listeners, publishers, supers)
    {Enum.sort_by(elements, & &1.key), listens ++ publishes, warnings, facts}
  end

  # The channels of the events by namespace and event class, and the
  # links to them. A method of another source that passes its event to a
  # publisher here (`SdmapJavaFlow`) publishes in the applications
  # that it shares with the artifact, if it shares one.
  defp event_links(java, listened, publishers, elements) do
    homes = SdmapSql.homes(java.artifact, elements)
    own = Enum.map(homes, &elem(&1, 1))
    artifacts = for %{type: "artifact"} = a <- elements, into: %{}, do: {a.source, a}

    reach =
      for source <- publishers |> Enum.map(& &1.method.source) |> Enum.uniq(), into: %{} do
        theirs = SdmapSql.homes(Map.get(artifacts, source, java.artifact), elements)
        shared = Enum.filter(own, &List.keymember?(theirs, &1, 1))
        {source, if(shared == [], do: own, else: shared)}
      end

    channels =
      for {home, namespace} <- homes,
          event <- Enum.map(publishers, & &1.event) ++ Enum.map(listened, &elem(&1, 0)),
          into: %{},
          do: {{namespace, event}, event_channel(home, namespace, event)}

    listens =
      for namespace <- own, {event, l} <- listened do
        Link.new("listens", l.method.id, channels[{namespace, event}].id, listen_attributes(l))
      end

    publishes =
      for namespace <- own,
          {event, group} <- Enum.group_by(publishers, & &1.event),
          {type, m, heuristic, lines} <-
            group
            |> Enum.filter(&(namespace in reach[&1.method.source]))
            |> Enum.map(&{"publishes", &1.method, &1.heuristic, &1.line})
            |> merge_heuristic(),
          do:
            Link.new(
              type,
              m.id,
              channels[{namespace, event}].id,
              use_attributes(heuristic, lines)
            )

    {channels, listens, publishes}
  end

  # What the other sources need to know of the events of this one: its
  # namespaces, its listeners with the classes above their event class,
  # and the channels it publishes on, each with its event class, the
  # classes above that and whether it is a declared type. Nothing in a map
  # with one `jar` source.
  defp event_facts(%{others: []}, _channels, _publishes, _listeners, _publishers, _supers),
    do: nil

  defp event_facts(java, channels, publishes, listeners, publishers, supers) do
    open = for %{below: true, event: e} <- publishers, do: e
    reached = MapSet.new(publishes, & &1.to)

    %{
      source: java.artifact.source,
      namespaces: for({{namespace, _event}, _channel} <- channels, uniq: true, do: namespace),
      listeners:
        for l <- listeners do
          {l.method.id, Events.hearing(l), listen_attributes(l),
           Events.super_types(java, l.event)}
        end,
      published:
        for {{namespace, event}, %{id: id}} <- Enum.sort(channels), id in reached do
          {namespace, id, event, Map.fetch!(supers, event), event in open}
        end
    }
  end

  # The listeners of the classes below a class that is published as a
  # declared type, each with that class: they may hear such an event.
  defp below(java, listeners, publishers) do
    open = for %{below: true, event: e} <- publishers, uniq: true, do: e

    for l <- listeners,
        open != [],
        above = Events.super_types(java, l.event),
        event <- open,
        event != l.event and event in above,
        do: {event, %{l | heuristic: true}}
  end

  defp undecided_warning(java, m) do
    Diagnostic.warning(
      :unresolved_event_type,
      "#{m.key}: listens to events that supportsEventType decides in code, naming no event class",
      %{"source" => java.artifact.source, "item" => "artifact", "element" => m.id}
    )
  end

  defp event_channel(home, namespace, event) do
    Element.new(
      "channel",
      home.source,
      Contract.key("spring_event", namespace, event),
      name: Descriptor.simple_name(event),
      parent: home.id,
      layers: ["messaging"],
      attributes: %{
        "contract" => Contract.attribute("message", "spring_event", namespace, event),
        "spring_event" => %{"class" => event}
      }
    )
  end

  defp listen_attributes(listener) do
    compact(%{
      "synchronous" => if(listener.synchronous, do: true),
      "phase" => listener.phase,
      "condition" => listener.condition,
      "heuristic" => if(listener.heuristic, do: true),
      "beans" => listener[:beans]
    })
  end

  # A link found both exactly and by a heuristic is exact; it holds the
  # lines of all the calls it was found at.
  defp merge_heuristic(links) do
    links
    |> Enum.group_by(fn {type, m, _, _} -> {type, m.id} end)
    |> Enum.sort()
    |> Enum.map(fn {_, [{type, m, _, _} | _] = same} ->
      {type, m, Enum.all?(same, fn {_, _, h, _} -> h end), Enum.map(same, &elem(&1, 3))}
    end)
  end

  # The attributes of a link from a method to a contract it uses: whether
  # it was found by a heuristic, and the source lines of the calls that use
  # it, sorted, if they are known.
  defp use_attributes(heuristic, lines) do
    lines = lines |> Enum.filter(&is_integer/1) |> Enum.sort() |> Enum.dedup()

    %{}
    |> then(&if(heuristic, do: Map.put(&1, "heuristic", true), else: &1))
    |> then(&if(lines != [], do: Map.put(&1, "lines", lines), else: &1))
  end

  defp channel_address(values, profile, text) do
    case ConfigValues.resolve_profile(values, profile, text) do
      {:ok, value, sources} -> {String.trim(value), sources, nil}
      {:error, reason} -> {text, [], reason}
    end
  end

  defp channel_namespace(values, profile, "kafka") do
    case ConfigValues.resolve_profile(values, profile, "${spring.kafka.bootstrap-servers}") do
      {:ok, servers, sources} -> {kafka_cluster(servers), sources}
      {:error, _} -> {nil, []}
    end
  end

  defp channel_namespace(_values, _profile, _system), do: {nil, []}

  # The cluster of a list of bootstrap servers: their host names, sorted,
  # without ports, user info or scheme, joined with commas.
  defp kafka_cluster(servers) do
    hosts =
      for server <- String.split(servers, ","),
          server = String.trim(server),
          server != "",
          host = server_host(server),
          host != "",
          uniq: true,
          do: host

    case Enum.sort(hosts) do
      [] -> nil
      sorted -> Enum.join(sorted, ",")
    end
  end

  defp server_host(server) do
    without_scheme = server |> String.split("://", parts: 2) |> List.last()
    hostport = without_scheme |> String.split("@") |> List.last() |> String.split("/") |> hd()

    case Regex.run(~r/\A\[([^\]]*)\]/, hostport) do
      [_, ipv6] -> String.downcase(ipv6)
      nil -> hostport |> String.split(":") |> hd() |> String.downcase()
    end
  end

  ## gRPC

  # The gRPC operations that Spring gRPC services expose and its clients
  # request (see `SdmapSpring.Grpc`): one per distinct namespace and gRPC
  # method over the profiles. An operation that an earlier analyzer
  # already created is linked, not created again.
  defp grpc(java, classes, values, archive, beans, bean_links) do
    read = &class_bytes(archive, &1)

    code = CodeValues.context(java, read, CodeValues.callers_of(archive.links))
    {channel_beans, bean_uses} = GrpcBeans.beans(java, classes, code)

    uses = Grpc.uses(java, classes, read, archive.links, grpc_bean_uses(java, bean_uses))
    servers = if uses == [], do: [], else: grpc_servers(values)

    found =
      for use <- uses,
          {namespace, from} <- grpc_namespaces(use, values, servers),
          uniq: true,
          do: %{key: {namespace, use.rpc["address"]}, use: use, from: from}

    groups = found |> Enum.group_by(& &1.key) |> Enum.sort()

    elements =
      for {{namespace, address}, [first | _] = group} <- groups,
          into: %{},
          do: {{namespace, address}, grpc_operation(java, namespace, address, first.use, group)}

    links =
      for {key, group} <- groups,
          {_, [u | _] = same} <-
            group |> Enum.group_by(&{&1.use.link, &1.use.method.id}) |> Enum.sort(),
          do:
            Link.new(
              u.use.link,
              u.use.method.id,
              elements[key].id,
              same
              |> Enum.flat_map(&Map.get(&1.use, :clients, []))
              |> clients_attribute(
                use_attributes(
                  Enum.all?(same, & &1.use.heuristic),
                  Enum.flat_map(same, &Map.get(&1.use, :lines, []))
                )
              )
            )

    new =
      for {_, e} <- Enum.sort_by(elements, &elem(&1, 0)),
          not Map.has_key?(java.by_id, e.id),
          do: e

    by_id = java.by_id |> Map.merge(beans) |> Map.merge(Map.new(new, &{&1.id, &1}))
    carries = grpc_carries(groups, elements, new, by_id)

    {services, represents} =
      SdmapSdk.Grpc.services(java.artifact, links, by_id, archive.links ++ bean_links)

    interceptors = Grpc.interceptors(java, classes, uses)
    existing = archive.links ++ bean_links ++ represents

    {setup, builds} =
      SdmapSdk.Grpc.setup(
        java.artifact,
        grpc_setup(java, classes, uses, values) ++
          grpc_bean_channels(channel_beans, values) ++
          for(i <- interceptors, do: interceptor_thing(i, by_id, existing)),
        Map.merge(by_id, Map.new(services, &{&1.id, &1})),
        archive.links ++ represents
      )

    intercepts = grpc_intercepts(java.artifact, interceptors, uses, values, by_id)
    {new ++ services ++ setup, links ++ carries ++ represents ++ builds ++ intercepts}
  end

  # Calls through channel beans, as uses of gRPC methods: heuristic, in the
  # namespace of the bean's target, through the bean's channel.
  defp grpc_bean_uses(java, bean_uses) do
    for u <- bean_uses,
        u.channel.target != nil,
        do: %{
          method: u.method,
          link: "requests",
          rpc: u.rpc,
          channel: nil,
          heuristic: true,
          lines: u.lines,
          target: u.channel.target,
          clients: [
            SdmapSpec.Id.element_id(
              "component",
              java.artifact.source,
              SdmapSdk.Grpc.channel_key("spring", u.channel.bean)
            )
          ]
        }
  end

  # The channel beans, with their targets in the configuration without a
  # profile, each representing its @Bean method.
  defp grpc_bean_channels(channel_beans, values) do
    for c <- channel_beans do
      {target, from} =
        if c.target, do: configured(values, c.target, "target"), else: {nil, []}

      SdmapSdk.Grpc.channel("spring", c.bean, target, from, [c.method])
    end
  end

  defp clients_attribute([], attributes), do: attributes

  defp clients_attribute(ids, attributes),
    do: Map.put(attributes, "clients", ids |> Enum.uniq() |> Enum.sort())

  # The messages that each new operation takes and gives, as `grpc_java`
  # recorded them.
  defp grpc_carries(groups, elements, new, by_id) do
    created = MapSet.new(new, & &1.id)

    for {key, [first | _]} <- groups,
        op = elements[key],
        MapSet.member?(created, op.id),
        rpc = first.use.rpc,
        link <- SdmapSdk.Grpc.carries(op, rpc["request"], rpc["response"], by_id),
        do: link
  end

  # An interceptor stands for its bean (or class), or the @Bean method
  # that builds it.
  defp interceptor_thing(i, by_id, existing) do
    represented =
      if i.element.type == "unit",
        do: SdmapSdk.Grpc.representative(i.element, by_id, existing),
        else: i.element

    SdmapSdk.Grpc.interceptor("spring", i.id, i.name, i.side, [represented])
  end

  # Global server interceptors apply to every Spring gRPC service, global
  # client interceptors to every channel of Spring gRPC, the others to the
  # services that name them.
  defp grpc_intercepts(artifact, interceptors, uses, values, by_id) do
    services =
      for u <- uses, u.link == "exposes", uniq: true, do: class_key(u.method)

    channels =
      for name <- Grpc.channel_names(values, uses), do: SdmapSdk.Grpc.channel_key("spring", name)

    for i <- interceptors,
        {to_key, global} <- intercepted(i, services, channels),
        uniq: true,
        do:
          SdmapSdk.Grpc.intercepts(artifact, "spring", i.id, to_key,
            from: SdmapSdk.Grpc.intercept_call(artifact, i.id, by_id),
            global: global,
            order: i.order
          )
  end

  defp intercepted(%{applies: :all, side: "server"}, services, _channels),
    do: for(c <- Enum.sort(services), do: {SdmapSdk.Grpc.service_key(c), true})

  defp intercepted(%{applies: :all, side: "client"}, _services, channels),
    do: for(c <- channels, do: {c, true})

  defp intercepted(%{applies: classes}, services, _channels),
    do: for(c <- classes, c in services, do: {SdmapSdk.Grpc.service_key(c), false})

  defp class_key(method), do: method.key |> String.split("#", parts: 2) |> hd()

  # What Spring gRPC builds: the server, if it registers services, and a
  # channel for each channel name that the code uses or the configuration
  # names, with the values of the configuration without a profile.
  defp grpc_setup(java, classes, uses, values) do
    if Grpc.spring_grpc?(java, classes) do
      server =
        if Enum.any?(uses, &(&1.link == "exposes")) do
          {port, from} = configured(values, "${spring.grpc.server.port:9090}", "port")
          [SdmapSdk.Grpc.server("spring", port, from)]
        else
          []
        end

      channels =
        for name <- Grpc.channel_names(values, uses) do
          {target, from} = Grpc.channel_target(values, "default", name)
          SdmapSdk.Grpc.channel("spring", name, target, resolved_from("target", from))
        end

      server ++ channels
    else
      []
    end
  end

  defp configured(values, text, part) do
    case ConfigValues.resolve_profile(values, "default", text) do
      {:ok, value, sources} -> {value, resolved_from(part, sources)}
      {:error, _} -> {nil, []}
    end
  end

  # The namespaces of the application's own services, one per distinct
  # namespace over the profiles, with where they came from.
  defp grpc_servers(values) do
    values
    |> deployments()
    |> Enum.group_by(& &1.namespace, & &1.resolved_from)
    |> Enum.map(fn {namespace, froms} ->
      {namespace, froms |> List.flatten() |> Enum.filter(&(&1["part"] == "namespace"))}
    end)
    |> Enum.sort_by(&(elem(&1, 0) || ""))
  end

  defp grpc_namespaces(%{target: target}, values, _servers) do
    for profile <- ConfigValues.profiles(values),
        {:ok, value, sources} <- [ConfigValues.resolve_profile(values, profile, target)],
        uniq: true,
        do: {Contract.grpc_namespace(value), resolved_from("namespace", sources)}
  end

  defp grpc_namespaces(%{channel: nil}, _values, servers), do: servers

  defp grpc_namespaces(%{channel: channel}, values, _servers) do
    for profile <- ConfigValues.profiles(values), uniq: true do
      {namespace, sources} = Grpc.channel_namespace(values, profile, channel)
      {namespace, resolved_from("namespace", sources)}
    end
  end

  defp grpc_operation(java, namespace, address, use, group) do
    [service, method] = String.split(address, "/", parts: 2)

    Element.new("operation", java.artifact.source, Contract.key("grpc", namespace, address),
      name: SdmapSdk.Grpc.names(address)["short_name"],
      parent: java.artifact.id,
      layers: ["grpc"],
      attributes:
        compact(%{
          "contract" => Contract.attribute("call", "grpc", namespace, address),
          "resolved_from" => group |> Enum.flat_map(& &1.from) |> sorted_resolved_from(),
          "grpc" =>
            compact(%{
              "service" => service,
              "method" => method,
              "streaming" => use.rpc["streaming"]
            })
        })
        |> Map.merge(SdmapSdk.Grpc.names(address))
    )
  end

  ## Remote endpoints

  # The operations that Feign clients and Spring's HTTP clients request.
  defp remotes(java, classes, clients, feign_clients) do
    feign =
      for r <- Clients.remote_endpoints(java, classes),
          m <- r.methods,
          do: %{
            namespace: service_namespace(r.service),
            http_method: r.http_method,
            path: r.path,
            service: r.service,
            method: m,
            heuristic: false,
            resolved_from: [],
            clients: feign_clients_of(java, classes, feign_clients, m)
          }

    found =
      (feign ++ clients)
      |> Enum.group_by(&{&1.namespace, Contract.http_address(&1.http_method, &1.path)})
      |> Enum.sort()
      |> Enum.map(fn {{namespace, address}, [first | _] = group} ->
        service = Map.get(first, :service)

        element =
          Element.new("operation", java.artifact.source, Contract.key("http", namespace, address),
            name: [first.http_method, first.path] |> Enum.reject(&is_nil/1) |> Enum.join(" "),
            parent: java.artifact.id,
            layers: ["clients"],
            attributes:
              compact(%{
                "contract" => Contract.attribute("call", "http", namespace, address),
                "resolved_from" =>
                  group |> Enum.flat_map(& &1.resolved_from) |> sorted_resolved_from(),
                "http" =>
                  compact(%{
                    "method" => first.http_method,
                    "path" => first.path,
                    "service" => service
                  })
              })
          )

        {element, request_links(group, element)}
      end)

    {Enum.map(found, &elem(&1, 0)), Enum.flat_map(found, &elem(&1, 1))}
  end

  # One link per requesting method, heuristic only if every way it was
  # found is, with the clients it goes through, if any.
  defp request_links(group, element) do
    for {_, [r | _] = rs} <- group |> Enum.group_by(& &1.method.id) |> Enum.sort() do
      heuristic = Enum.all?(rs, & &1.heuristic)
      clients = rs |> Enum.flat_map(&Map.get(&1, :clients, [])) |> Enum.uniq() |> Enum.sort()
      attributes = use_attributes(heuristic, Enum.map(rs, &Map.get(&1, :line)))

      attributes =
        if clients == [],
          do: attributes,
          else: Map.put(attributes, "clients", Enum.map(clients, &client_id(element, &1)))

      Link.new("requests", r.method.id, element.id, attributes)
    end
  end

  # Spring Data JPA's named queries beside the classes.
  defp named_queries_file(archive) do
    with prefix when is_binary(prefix) <- archive.prefix,
         {:ok, content} <- read_entry(archive, prefix <> "META-INF/jpa-named-queries.properties") do
      content
    else
      _ -> nil
    end
  end

  # An EAR holds its classes in its modules.
  defp class_bytes(archive, class) do
    case archive.prefix do
      nil -> {:error, :no_classes}
      prefix -> read_entry(archive, prefix <> String.replace(class.key, ".", "/") <> ".class")
    end
  end

  defp read_entry(archive, entry) do
    case archive.classes do
      %{^entry => read} ->
        read

      _ ->
        with %{} = e <- Map.get(archive.by_name, entry, {:error, :missing}),
             do: Zip.read(archive.bytes, e)
    end
  end

  # The class files below the classpath root, each read once, since most
  # steps read them all; by entry name, the first entry of a name.
  defp class_entries(_bytes, _entries, nil), do: %{}

  defp class_entries(bytes, entries, prefix) do
    for e <- Enum.reverse(entries),
        String.starts_with?(e.name, prefix) and String.ends_with?(e.name, ".class"),
        into: %{},
        do: {e.name, Zip.read(bytes, e)}
  end

  defp placeholder_warnings(java, problems) do
    for {class, text, reason} <-
          problems |> Enum.uniq() |> Enum.sort_by(&{elem(&1, 0).key, elem(&1, 1)}) do
      Diagnostic.warning(
        :unresolved_placeholder,
        "#{class.key}: the address #{inspect(text)} stays as written: #{placeholder_reason(reason)}",
        %{"source" => java.artifact.source, "item" => "artifact", "element" => class.id}
      )
    end
  end

  ## HTTP clients

  # The ids of the setup components of the clients a request is made on.
  defp with_clients(request, java, http_clients) do
    class = request[:class] || java.by_id[request.method.parent]

    case HttpClientSetup.clients_of(java, http_clients, class, Map.get(request, :receiver)) do
      [] -> request
      beans -> Map.put(request, :clients, beans)
    end
  end

  # The Feign clients whose interface declares or inherits a method.
  defp feign_clients_of(java, classes, feign_clients, method) do
    for c <- feign_clients,
        class = Enum.find(classes, &(&1.key == c.bean)),
        class != nil,
        Enum.any?(Java.hierarchy(java, class), &(&1.id == method.parent)),
        do: c.bean
  end

  defp client_id(%Element{source: source}, bean),
    do: SdmapSpec.Id.element_id("component", source, HttpClientSetup.client_key(bean))

  # The setup of HTTP (`setup http`): a component for each client, which
  # represents its @Bean method, if any, and for each
  # interceptor, which represents its class or the @Bean method of its
  # lambda, linked to the clients with `intercepts` in the order they run.
  defp http_setup(_java, [], _beans, _existing), do: {[], []}

  defp http_setup(java, clients, beans, existing) do
    artifact = java.artifact
    by_id = Map.merge(java.by_id, beans)

    client_things = Enum.map(clients, &client_thing/1)

    interceptor_things =
      for i <-
            clients
            |> Enum.flat_map(& &1.interceptors)
            |> Enum.uniq_by(& &1.id)
            |> Enum.sort_by(& &1.id) do
        represented =
          case represented(java, i.represents) do
            nil -> []
            element -> [SdmapSdk.Grpc.representative(element, by_id, existing)]
          end

        %{
          framework: "spring",
          key: HttpClientSetup.interceptor_key(i.id),
          name: i.name,
          kind: "interceptor",
          members: %{"side" => "client"},
          resolved_from: [],
          methods: represented
        }
      end

    {elements, links} =
      SdmapSdk.Setup.things(
        artifact,
        {"http", "HTTP"},
        client_things ++ interceptor_things,
        by_id,
        existing
      )

    intercepts =
      for c <- clients,
          {i, order} <- Enum.with_index(c.interceptors),
          uniq: true,
          do:
            SdmapSdk.Aspect.intercepts(
              interceptor_code(java, i),
              SdmapSpec.Id.element_id(
                "component",
                artifact.source,
                HttpClientSetup.client_key(c.bean)
              ),
              phase: i.phase,
              mechanism: "pipeline",
              binding: if(i.global, do: "global", else: "registration"),
              stage: "transport",
              order: order
            )

    {elements, links ++ intercepts}
  end

  # A client bean stands for its @Bean method. A Feign client stands for
  # nothing: its interface's methods are the requests, which its
  # interceptors frame, not every call of them.
  defp client_thing(c) do
    %{
      framework: "spring",
      key: HttpClientSetup.client_key(c.bean),
      name: c.name,
      kind: "client",
      members: %{"name" => c.name, "class" => c.type},
      resolved_from: [],
      methods: List.wrap(c.method)
    }
  end

  # A class, or else a method, by its key.
  defp represented(_java, nil), do: nil

  defp represented(java, key),
    do:
      java.types[key] ||
        java.by_id[SdmapSpec.Id.element_id("function", java.artifact.source, key)]

  # The method whose code runs: a lambda's body, else the method `runs`
  # of the interceptor's class, if the map holds it; else the
  # interceptor's component.
  defp interceptor_code(java, interceptor),
    do: interceptor_code(java, interceptor, &HttpClientSetup.interceptor_key/1)

  defp interceptor_code(java, %{id: id, code: code, runs: runs}, key) do
    method =
      case code do
        nil ->
          with %Element{} = element <- java.types[id] do
            Enum.find(
              Java.methods(java, element),
              &(Java.method_name(&1) == runs and
                  "bridge" not in (&1.attributes["access"] || []) and
                  "synthetic" not in (&1.attributes["access"] || []))
            )
          end

        key ->
          java.by_id[SdmapSpec.Id.element_id("function", java.artifact.source, key)]
      end

    case method do
      %Element{id: method_id} ->
        method_id

      _ ->
        SdmapSpec.Id.element_id("component", java.artifact.source, key.(id))
    end
  end

  ## Messaging setup

  # The setup keys of the templates that each send is made on, by the
  # method that decides its channel and the line there.
  defp publish_templates(java, by_system, receivers, senders) do
    found =
      for %{sent: {method_id, _} = sent} = send <- senders,
          {:ok, receiver} <- [Map.fetch(receivers, sent)],
          class = java.by_id[java.by_id[method_id].parent],
          {system, templates} <- by_system,
          bean <- MessagingSetup.templates_of(java, templates, class, receiver),
          uniq: true,
          do: {{send.method.id, send.line}, MessagingSetup.template_key(system, bean)}

    Enum.group_by(found, &elem(&1, 0), &elem(&1, 1))
  end

  # A `publishes` link names the templates its sends are made on.
  defp with_templates(attributes, java, "publishes", method, lines, publish_templates) do
    ids =
      for line <- List.wrap(lines),
          key <- Map.get(publish_templates, {method.id, line}, []),
          uniq: true,
          do: setup_id(java, key)

    if ids == [], do: attributes, else: Map.put(attributes, "clients", Enum.sort(ids))
  end

  defp with_templates(attributes, _java, _type, _method, _lines, _publish_templates),
    do: attributes

  defp setup_id(java, key), do: SdmapSpec.Id.element_id("component", java.artifact.source, key)

  # The setup of Kafka or AMQP (RabbitMQ): a component for each template
  # and listener container factory, which represents its @Bean method, if
  # any, and for each interceptor. A template's interceptors intercept it;
  # a factory's intercept each listener method that it runs.
  defp messaging_setup(_java, _classes, _system, {[], []}, _beans, _existing), do: {[], []}

  defp messaging_setup(java, classes, {system, tech}, {templates, factories}, beans, existing) do
    by_id = Map.merge(java.by_id, beans)
    key = &MessagingSetup.interceptor_key(system, &1)
    producing = templates |> Enum.flat_map(& &1.interceptors) |> MapSet.new(& &1.id)

    interceptor_things =
      for i <-
            (templates ++ factories)
            |> Enum.flat_map(& &1.interceptors)
            |> Enum.uniq_by(& &1.id)
            |> Enum.sort_by(& &1.id) do
        %{
          framework: "spring",
          key: key.(i.id),
          name: i.name,
          kind: "interceptor",
          members: %{
            "side" => if(MapSet.member?(producing, i.id), do: "producer", else: "consumer")
          },
          resolved_from: [],
          methods: represented_by(java, i, by_id, existing)
        }
      end

    {elements, links} =
      SdmapSdk.Setup.things(
        java.artifact,
        tech,
        Enum.map(
          templates,
          &bean_thing(MessagingSetup.template_key(system, &1.bean), &1, "template")
        ) ++
          Enum.map(
            factories,
            &bean_thing(MessagingSetup.factory_key(system, &1.bean), &1, "listener_factory")
          ) ++
          interceptor_things,
        by_id,
        existing
      )

    producer =
      for t <- templates,
          {i, order} <- Enum.with_index(t.interceptors),
          uniq: true,
          do:
            messaging_intercepts(
              java,
              {key, i},
              setup_id(java, MessagingSetup.template_key(system, t.bean)),
              order
            )

    by_factory = Map.new(factories, &{&1.bean, &1})

    consumer =
      for {^system, _channel, m} <- Messaging.listeners(java, classes),
          f = by_factory[MessagingSetup.factory_of(java, system, m)],
          f != nil,
          {i, order} <- Enum.with_index(f.interceptors),
          uniq: true,
          do: messaging_intercepts(java, {key, i}, m.id, order)

    {elements, links ++ producer ++ consumer}
  end

  defp bean_thing(key, bean, kind) do
    %{
      framework: "spring",
      key: key,
      name: bean.bean,
      kind: kind,
      members: %{"name" => bean.bean, "class" => bean.type},
      resolved_from: [],
      methods: List.wrap(bean.method)
    }
  end

  defp represented_by(java, interceptor, by_id, existing) do
    case represented(java, interceptor.represents) do
      nil -> []
      element -> [SdmapSdk.Grpc.representative(element, by_id, existing)]
    end
  end

  defp messaging_intercepts(java, {key, interceptor}, to, order) do
    SdmapSdk.Aspect.intercepts(
      interceptor_code(java, interceptor, key),
      to,
      phase: interceptor.phase,
      mechanism: "pipeline",
      binding: if(interceptor.global, do: "global", else: "registration"),
      stage: "transport",
      order: order
    )
  end

  defp interceptor_warnings(java, unresolved) do
    for u <- unresolved do
      at = if u.line, do: " (line #{u.line})", else: ""

      Diagnostic.warning(
        :interceptor_not_resolved,
        "#{u.method.key}#{at}: an HTTP client registers an interceptor whose class the code does not show, such as a lambda",
        %{"source" => java.artifact.source, "item" => "artifact", "element" => u.method.id}
      )
    end
  end

  defp url_warnings(java, unresolved) do
    for u <- Enum.sort_by(unresolved, &{&1.method.key, &1.line}) do
      at = if u.line, do: " (line #{u.line})", else: ""

      Diagnostic.warning(
        :unresolved_url,
        "#{u.method.key}#{at}: the URL of an HTTP request has no constant part, so its operation is not known",
        %{"source" => java.artifact.source, "item" => "artifact", "element" => u.method.id}
      )
    end
  end

  defp channel_warnings(java, unresolved) do
    for s <- unresolved |> Enum.uniq_by(&{&1.method.key, &1.line}) do
      at = if s.line, do: " (line #{s.line})", else: ""

      Diagnostic.warning(
        :unresolved_channel,
        "#{s.method.key}#{at}: the topic or queue of a message has no constant part, so its channel is not known",
        %{"source" => java.artifact.source, "item" => "artifact", "element" => s.method.id}
      )
    end
  end

  defp placeholder_reason({:unresolved, key}), do: "no value or default for #{key}"
  defp placeholder_reason({:cycle, key}), do: "the value of #{key} leads back to it"
  defp placeholder_reason(:too_deep), do: "placeholders nested too deep"

  # A Feign client's service is a namespace if it is a plain name, not a
  # `${…}` placeholder or a URL.
  defp service_namespace(service) do
    if String.contains?(service, ["${", "/", ":"]), do: nil, else: Contract.namespace(service)
  end

  # Operations of the same address and namespace are one element, such as
  # an endpoint that two mappings spell differently, or an endpoint that the
  # artifact both serves and requests. The first by key and name gives the
  # name; layers and technology attributes are joined.
  defp merge_contracts(elements) do
    elements
    |> Enum.sort_by(&{&1.key, &1.name})
    |> Enum.chunk_by(& &1.id)
    |> Enum.map(fn [first | rest] ->
      Enum.reduce(rest, first, fn e, acc ->
        %{
          acc
          | layers: Enum.sort(Enum.uniq(acc.layers ++ e.layers)),
            attributes:
              Map.merge(acc.attributes, e.attributes, fn
                "contract", c, _ -> c
                _technology, a, b when is_map(a) and is_map(b) -> Map.merge(b, a)
                _key, a, _ -> a
              end)
        }
      end)
    end)
  end

  ## Jobs

  defp jobs(java, classes) do
    found =
      for class <- classes,
          method <- Java.methods(java, class),
          attrs <- Beans.schedules(java, method),
          do: {schedule_address(attrs), attrs, class, method}

    # One trigger per schedule, named after the methods it starts (such as
    # `CleanupJob.run`); its address is the schedule.
    by_address =
      found
      |> Enum.group_by(&elem(&1, 0))
      |> Map.new(fn {address, [{_, attrs, _, _} | _] = runs} ->
        name =
          runs
          |> Enum.map(fn {_, _, class, method} ->
            (class.key |> String.split(".") |> List.last()) <> "." <> Java.method_name(method)
          end)
          |> Enum.uniq()
          |> Enum.sort()
          |> Enum.join(", ")

        {address,
         Element.new("trigger", java.artifact.source, Contract.key("schedule", nil, address),
           name: name,
           parent: java.artifact.id,
           layers: ["jobs", "spring"],
           attributes: %{
             "contract" => Contract.attribute("trigger", "schedule", nil, address),
             "schedule" => attrs
           }
         )}
      end)

    links =
      for {address, _attrs, _class, method} <- found,
          do: Link.new("handles", method.id, by_address[address].id)

    {by_address |> Map.values() |> Enum.sort_by(& &1.key), Enum.uniq_by(links, &Link.sort_key/1)}
  end

  @schedule_parts ~w(cron zone fixed_rate fixed_delay initial_delay time_unit)

  # The canonical address of a schedule (see the technology `schedule`).
  defp schedule_address(attrs) do
    case for(k <- @schedule_parts, v = attrs[k], v != nil, do: "#{k} #{v}") do
      [] -> "unspecified"
      parts -> Enum.join(parts, ", ")
    end
  end

  ## Configuration

  defp config(java, classes, files, environment) do
    defined =
      for f <- files,
          {:ok, profile} <- [Config.config_file(f.path)],
          key <- elem(file_keys(f), 0),
          do: {key, f.entry, profile}

    file_keys = defined |> Enum.map(&elem(&1, 0)) |> Enum.uniq()

    reads =
      Enum.uniq(
        for(class <- classes, read <- class_reads(java, class, file_keys), do: read) ++
          environment.reads
      )

    keys =
      Enum.uniq(
        file_keys ++
          Enum.map(reads, &elem(&1, 1)) ++
          Map.keys(environment.required) ++ MapSet.to_list(environment.secret)
      )

    by_key = Enum.group_by(defined, &elem(&1, 0))

    properties =
      Map.new(keys, fn key ->
        defs = Map.get(by_key, key, [])

        {key,
         Element.new("config_property", java.artifact.source, key,
           parent: java.artifact.id,
           layers: ["config"],
           attributes:
             compact(%{
               "defined_in" => defs |> Enum.map(&elem(&1, 1)) |> Enum.uniq() |> Enum.sort(),
               "profiles" => defs |> Enum.map(&elem(&1, 2)) |> Enum.uniq() |> Enum.sort(),
               "required" => environment.required[key],
               "secret" => MapSet.member?(environment.secret, key) || nil
             })
         )}
      end)

    links = for {from, key} <- reads, do: Link.new("reads_config", from.id, properties[key].id)
    {properties |> Map.values() |> Enum.sort_by(& &1.key), links}
  end

  # The keys a configuration file defines, and the lines of a YAML file
  # that were skipped.
  defp file_keys(f) do
    if Path.extname(f.path) in [".yml", ".yaml"],
      do: Yaml.keys(f.content),
      else: {Properties.keys(f.content), []}
  end

  defp config_warnings(java, files) do
    for f <- files,
        {:ok, _profile} <- [Config.config_file(f.path)],
        {line, reason} <- elem(file_keys(f), 1) do
      Diagnostic.warning(
        :skipped_yaml_line,
        "skipped line #{line} of a YAML configuration file: #{yaml_reason(reason)}",
        %{"source" => java.artifact.source, "item" => "artifact", "entry" => f.entry}
      )
    end
  end

  defp yaml_reason(:merge_key), do: "merge keys (<<) are not followed"
  defp yaml_reason(:complex_key), do: "complex keys (?) are not supported"
  defp yaml_reason(:tab_indent), do: "tabs are not allowed for indentation"
  defp yaml_reason(:too_deep), do: "nested too deep"
  defp yaml_reason(:unknown), do: "not a key"

  # {element, key} pairs: what the class and its methods read.
  defp class_reads(java, class, file_keys) do
    # A @ConfigurationProperties class binds the keys of its fields.
    bound =
      case Beans.properties_prefix(java, class) do
        nil -> []
        prefix -> Beans.bound_keys(class, prefix)
      end

    xml = for bean <- Map.get(java.xml_beans, class.key, []), key <- bean.keys, do: key
    own = Enum.uniq(Beans.value_keys(java, class) ++ bound ++ xml)

    methods =
      for m <- Java.methods(java, class),
          key <- Beans.value_keys(java, m) ++ bound_by_prefix(java, m, file_keys),
          do: {m, key}

    for(key <- own, do: {class, key}) ++ methods
  end

  # A @ConfigurationProperties @Bean method binds the keys under its prefix.
  defp bound_by_prefix(java, method, file_keys) do
    case Beans.properties_prefix(java, method) do
      nil -> []
      prefix -> prefixed(file_keys, prefix)
    end
  end

  defp prefixed(keys, prefix), do: Enum.filter(keys, &String.starts_with?(&1, prefix <> "."))

  ## Templates rendered by controllers

  defp renders(_java, _archive, _classes, []), do: {[], []}

  defp renders(java, archive, classes, templates) do
    by_view =
      for t <- Enum.sort_by(templates, & &1.key),
          view = t.attributes["view_name"],
          view != nil,
          reduce: %{} do
        acc -> Map.put_new(acc, view, t)
      end

    results =
      for class <- classes, renders_views?(java, class) do
        entry = archive.prefix <> String.replace(class.key, ".", "/") <> ".class"

        case parse_class(archive, entry) do
          {:ok, parsed} ->
            {:ok, class_renders(java, class, parsed, by_view)}

          {:error, reason} ->
            {:error,
             warning(:invalid_class_file, "skipped a class file: #{reason}", archive, entry)}
        end
      end

    {for({:ok, links} <- results, link <- links, do: link), for({:error, d} <- results, do: d)}
  end

  # Annotated controllers without response bodies, and beans declared in
  # Spring XML as URL handlers.
  defp renders_views?(java, class) do
    Web.view_controller?(java, class) or
      (Map.has_key?(java.xml_beans, class.key) and
         "controller" in Beans.stereotypes(java, class))
  end

  defp parse_class(archive, name) do
    with {:ok, bytes} <- read_entry(archive, name), do: ClassFile.parse(bytes)
  end

  defp class_renders(java, class, parsed, by_view) do
    methods = Map.new(Java.methods(java, class), &{&1.key, &1})

    for m <- parsed.methods,
        element = methods["#{class.key}##{m.name}#{m.descriptor}"],
        element != nil,
        not Web.response_body?(java, element),
        view <- Enum.uniq(m.strings),
        template = by_view[view],
        template != nil,
        do: Link.new("renders", element.id, template.id, %{"heuristic" => true})
  end

  ## Components

  # A bean for each class with a stereotype, which represents the class.
  # An annotation type with a stereotype is a custom stereotype, not a bean.
  defp components(java, classes) do
    classes
    |> Enum.reject(&(&1.attributes["kind"] == "annotation"))
    |> Enum.flat_map(fn class ->
      case Beans.stereotypes(java, class) do
        [] ->
          []

        stereotypes ->
          component =
            Element.new("component", java.artifact.source, class.key,
              name: class.name,
              parent: java.artifact.id,
              layers: ["spring"],
              attributes: %{"framework" => "spring", "stereotypes" => stereotypes}
            )

          [{component, Link.new("represents", component.id, class.id)}]
      end
    end)
    |> Enum.unzip()
  end

  # Entry links with the beans that each method runs on, where they are not
  # just of its own class.
  defp with_beans(links, java) do
    below = Beans.below(java)

    for %{attributes: a} = l <- links do
      if l.type in ["listens", "handles"] and not is_map_key(a, "beans"),
        do: %{
          l
          | attributes: Map.merge(a, on_beans(Beans.running(java, below, java.by_id[l.from])))
        },
        else: l
    end
  end

  defp on_beans(nil), do: %{}
  defp on_beans(keys), do: %{"beans" => keys}

  ## Enrichments

  defp enrichments(java, classes, endpoints, requests, channel_links, archive) do
    handler_ids =
      for {_, links} <- endpoints, l <- links, into: MapSet.new(), do: l.from

    views = Views.facts(java, classes, handler_ids, &class_bytes(archive, &1))

    listener_ids = for l <- channel_links, l.type == "listens", into: MapSet.new(), do: l.from

    client_ids = MapSet.new(requests, & &1.from)

    ids = %{handler: handler_ids, listener: listener_ids, client: client_ids}

    Enum.flat_map(classes, fn class ->
      stereotypes = Beans.stereotypes(java, class)

      class_enrichment =
        if stereotypes == [],
          do: [],
          else: [
            Enrichment.new(class.id,
              layers: ["spring"],
              attributes: %{"spring" => %{"stereotypes" => stereotypes}}
            )
          ]

      method_enrichments =
        for m <- Java.methods(java, class),
            roles = method_roles(java, m, ids),
            roles != [],
            do:
              Enrichment.new(m.id,
                layers: ["spring"],
                attributes: %{"spring" => Map.put(Map.get(views, m.id, %{}), "roles", roles)}
              )

      class_enrichment ++ method_enrichments
    end)
  end

  defp method_roles(java, method, ids) do
    [
      {"handler", MapSet.member?(ids.handler, method.id)},
      {"listener", MapSet.member?(ids.listener, method.id)},
      {"client", MapSet.member?(ids.client, method.id)},
      {"scheduled", Beans.schedules(java, method) != []},
      {"bean", Beans.bean_method?(java, method)}
    ]
    |> Enum.filter(&elem(&1, 1))
    |> Enum.map(&elem(&1, 0))
    |> Enum.sort()
  end

  defp compact(map) do
    map |> Enum.reject(fn {_, v} -> is_nil(v) or v == [] end) |> Map.new()
  end
end
