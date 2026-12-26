<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: CC-BY-4.0
-->

# Changelog

All notable changes to `sdmap_spec` are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added
- The nodes of `control_flow` say what runs in parallel (`parallel`) and
  where the code waits for it (`waits_for`), see "Code that runs in
  parallel". Both are optional.

### Changed
- "Lambdas" says which code the `jar` analyzer shows as possible or not at
  all where an object of the JDK runs it only later, such as a `Thread`.
  The schemas do not change.
- "Objects handed to code outside the map" says when a call of the JDK
  surely runs a method of the object that it gets, and which it never
  runs. The schemas do not change.
- `objects` also names what a `create` node of a container holds, and
  what the results of tasks, queues and atomic references hold, also where
  methods of the map pass the container on. The schemas do not change.
- "Calls that pass a proxy": the object that a call is made on decides
  whether it passes a proxy, no longer the class of the caller. The schemas
  do not change.
- "Lambdas" says that there is no `calls` link to the code of a lambda that
  nothing can run. "Narrowing a dispatched
  call" names fields that the code sets from themselves. The schemas do not
  change.
- `truncated` of a `control_flow`: the number of nodes after which a graph
  is cut is that of the analyzer (Java 5,000, BEAM 500), not always 500.
  The schemas do not change.
- The build also derives `calls` of an `exposes`, `listens` or `handles`
  link from the objects that the code behind the entry makes and hands
  over (`send(new PdfPort())`), not only from `beans`. The model and the
  schemas do not change.
- `objects` of a call also names the objects of collections and other
  containers that change later (`new ArrayList<>()` with `add`), as long
  as only code in sight fills them. The new optional attribute `objects`
  of a field of a `unit` lists the classes of the objects that the field,
  or the collection in it, holds. The schemas do not change.
- "Calls that Java makes by itself" describes the links with
  `handed: true` to `toString`, `equals`, `hashCode`, `compareTo`, the
  methods of serialization, `getMessage` of a caught exception and static
  initializers. The model and the schemas do not change.
- The attribute `calls` of an `exposes`, `listens` or `handles` link names,
  for a dispatched call, the methods that it reaches for the entry, and
  the build derives it from `beans`. The model and the schemas do not
  change.
- "Narrowing a dispatched call" also narrows a call on an object that the
  code makes in sight (`new PortA()`, by a factory method, or in a private
  or final field) to its class. The model and the schemas do not change.
- "Objects handed to code outside the map" says that a call on an object
  in a field that holds code of the map (`new Thread(this::work)`) may run
  it, as may a call that gets it from a field or in a collection, and that
  only the methods count which a common type of the platform declares. The
  model and the schemas do not change.
- "Objects handed to code outside the map" says that a call also reaches
  the objects, not only the lambdas, that code keeps in a field, returns
  or passes on behind a type outside the map. The model and the schemas do
  not change.
- The short `name` of a contract also holds for a call to another
  service (`POST /payments`, without the service), a method of a remote
  service (`Greeter/Chat`, without the package) and a configuration source
  (`DB_URL`, without the word for its kind). `short_name` of an operation
  can equal its `name`.
- The `name` of a contract is short: an event or message without the
  package of its class, a table or stored routine without its schema, a
  channel without its technology. The key and the attribute `contract`
  hold the full address as before.
- "Following a chain" has a rule 9 for an artifact that several
  applications contain. Its code is in the map once and has a
  realization link to the contract of each application where it uses
  what each has for itself, such as an event inside the process or a
  table. A chain is in the application of the element it starts at, and
  behind a contract in that of the contract; it follows only the link to
  the contract of that application. Before, the rules did not say so,
  and a reader that followed all of these links gave an endpoint of one
  application the listeners and tables of the others. The model and the
  schemas do not change.
- A `write` node of a control flow names what it stores (`value`), as a
  `return` does. `handed: true` also marks each of several lambdas or
  method references kept in a field that a call on the field may reach;
  one alone is a plain call.
- A listener of `ApplicationEvent`, and one of `PayloadApplicationEvent`
  without a payload class, also `listens` on the `spring_event` channels
  of payloads: Spring hands them a payload wrapped in a
  `PayloadApplicationEvent`.
- The address of a `spring_event` channel names a generic event class
  with its type argument where Spring delivers the event by that
  argument, such as
  `org.springframework.data.relational.core.mapping.event.AfterSaveEvent<com.example.Order>`
  for the lifecycle events of Spring Data. A listener of the class
  without an argument also listens on these channels.
- String constants appear in control flows as the language writes them,
  in conditions, `arguments`, the data flow and the `text` of a
  `return`, cut after 200 characters; before, they stood as `…`. A BEAM
  condition also names maps with keys of any constants, the bytes at the
  start of a binary, integers of any size, and the parts it can write of
  tests in a row (`match?({:ok, _}, arg1) and …`); a longer condition is
  cut instead of being `computed`. A `return` also has the `text` of a
  value the function computes from values with a text.
- Every file that a JAR ships besides its classes is a `resource_file`
  of the artifact (as the `jar` analyzer finds it), templates included:
  a `template` `represents` the `resource_file` of its file. The `path`
  of a `resource_file` or `template` is the file's path in its source,
  by which analyzers read it.
- HTML documents are the `template` and `resource_file` elements with
  the media type `text/html` of any source, such as the `priv/` files of
  an OTP application: a `screen`, and a shared `area`, is a child of the
  element that holds its document's file (the artifact or a `library`),
  and represents the `template` of its file, or else the
  `resource_file`. `ui.location.path` is the file's `path`.

### Added
- An `intercepts` link to a method may have `scope.objects`: the classes for
  whose objects the interceptor runs, where only some of the classes that
  inherit the method have it. The schema of the map has the new, optional
  field; maps without it stay valid.
- The new optional attribute `receives` of the node of a lambda in a
  `control_flow` lists what the call that gets the lambda gives it, one
  value for each of its parameters. "Narrowing a dispatched call" reads it.
- The node of a lambda in a `control_flow` may say where it runs: `runs`,
  the number of the node that runs it, if that is not the first that uses
  it, and `kept: true` if nothing in the method is known to run it. The
  link to its code then has `handed: true`. See "Lambdas".
- The attribute `objects` of a `call` node: the objects in a collection
  that the method makes and nothing changes later.
- An `exposes`, `listens` or `handles` link may name the `beans` its
  method is called on: the classes of the objects, where they are not
  just the class of the method. Where all such links of a method do and
  nothing in the map calls it, a call on `this` in it reaches the method
  of each of these classes for sure.
- Control flows say what viewers would otherwise have to know about a
  language: `text` of a `return` or a reference to a named function, how
  the language writes it; `standard_library` and `plain_result` of a
  `call`; and `plain_parameters`, the parameters that hold only plain
  values.
- Technology `grpc`: the attribute `java` of a message names its `builder`.
- Attributes for viewers, so that these need not know a technology:
  `shape` (`table`) of a `dataset`, `short_name` of an `operation`, and
  `shown_in`, the name of the group in which to show an `operation`, a
  `data_type`, a `library` or a `component`. The elements of the
  technologies `sql`, `grpc`, `cli`, `http`, `jvm_property`, of JSON schemas
  and of the libraries of Erlang/OTP and Elixir have them.
- Internal attributes (`$defs/internal_attributes`,
  `SdmapSpec.internal_attributes/0`): the attributes of elements that hold
  data for tools, such as `control_flow`. A viewer shows all others.
- `constructor: true` on a `call` node of a control flow that calls or
  refers to a constructor, so that viewers need not know how a language
  names it.
- Configuration keys of OTP releases: `config_property` elements for the
  keys that `sys.config` and `runtime.exs` set and that code reads with
  `Application.get_env` and its kin, such as `my_app.MyApp.Repo.username`,
  with `binds` and `requires` links to the environment variables that
  `runtime.exs` reads for them, and `reads_config` links from the
  functions that read them.
- Resource files of OTP applications: each file in `priv/` of an
  application of an OTP release is a `resource_file` under its `library`
  (key `<application>/priv/<path>`). A `reads_resource` link may also lead
  from a `unit` that read the file when it was compiled (Elixir's
  `@external_resource`), with `compile_time: true`.
- Attribute `stored_as` of a `unit`: whether a database holds its objects,
  as an `entity` of their own or `embedded` in others.
- Technology `grpc`: a field of a message whose type is a message or enum
  has `ref`, as in JSON schemas; a single field of an enum type is marked
  `always_set`.
- Attribute `containers` of an `artifact` (and of a `library` whose code
  comes from a referenced map): what the generic types that the code names
  hold (`many`, `optional` or `one`) and in which type argument.
- Data types of JSON schemas: a schema that an artifact ships, its
  object and enum definitions and the enums of their properties are
  `data_type`s of the layer `json_schema`, with an attribute
  `json_schema` (`file`, `kind`, `fields`, `values`). A `dataset` whose
  content follows a schema `carries` its data type, without attributes.
- Technology `java`: code may `request` the contract of a method that it
  reaches only through a framework, such as a bean that Spring Security
  calls for a login, with `heuristic: true` where the framework's setup
  is not read.
- Technology `startup`: the start of an application as a `trigger`, one
  per application, in the application's namespace and with the address
  `start`. The code that runs because the application starts `handles`
  it, so that what this code does has an entry to be found from.
- A component that represents several classes runs the methods of each
  of them where a dispatched call is narrowed, and the bean of a Spring
  Data repository represents the classes with the code of its fragments
  besides its interface. A method of such a class `implements` the
  method of another interface of the repository that it replaces, with
  the repository as `via`.
- BEAM units: the `fields` of a struct or exception, in the order of
  `defstruct`, each public and without a type, and `references` links to
  every unit of the map whose module a module's code or literals name.
- Technology `beam`: the public API of code on the BEAM (Erlang, Elixir),
  the exported functions and macros and the callbacks of behaviours of an
  OTP application, as `operation` contracts in the namespace of the
  application, addressed by module, function and arity
  (`SdmapSdk.Element#new/3`). Like `java`, it is a map's exposed entry
  point only if the map has no other one (`SdmapSpec.Contract.exposed/2`,
  `SdmapSpec.Contract.api?/1`, `SdmapSpec.Contract.beam_address/3`).
- The attribute `steps` of a function, beside `control_flow`: what a
  technology writes as several nodes, marked by the analyzer that knows
  it, so that viewers need no rules for a language. The first kinds are
  `iteration` (a loop over elements with the calls that walk them),
  `creation` (an object created one attribute after the other, and which
  value goes into which attribute), `chain` (elements that go through a
  chain of operators, and what each does in words that hold for every
  technology) and `mechanics` (nodes that the source does not say).
- `indirect: true` on a `call` node that runs code chosen only at run
  time, such as by reflection.
- The attribute `calls` of `exposes`, `listens` and `handles` links: for
  each method that serves several entries in branches of its own, such as
  a function with a clause for each command of a command line, the
  methods it calls for this entry. A `cli` command is exposed by the
  function that runs it, with these calls, instead of the one that reads
  its words.
- Objects handed to code outside the map: a `calls` link may carry
  `handed: true` where a method does not call the linked method itself but
  hands an object that has it to code outside the map (`executor.execute(new
  Task())` runs `Task.run()`), and the `call` or `create` node lists the
  methods as `handed`. What lies behind such a link is possible, not
  certain.
- A node with `lambda: true` has the values that a lambda captures as
  `from` and the object that a method reference is bound to as `on`.
  "Narrowing a dispatched call" uses them: a reference to a method of the
  object it is called on runs on what the call that gets it is made on,
  and a parameter of a lambda's body is what the lambda captures or what
  that call is made on.
- Code in several sources: `calls`, `overrides` and `implements` links
  lead from one source to another where the code of one application is
  spread over several, and a method inherited from a class of another
  source is the method declared there. A class that several sources hold
  counts for the first source by id.
- The technology `cli`: a command of a program started from a command
  line, such as `sdmap query entries`, is an `operation` of the concept
  `call`, addressed by the program's name and the words of the command,
  with its options as `argument` contracts. For OTP releases, the
  commands that a public `main/1` tells apart; for Java, picocli and
  Spring Shell are described.
- "The order within a method": following a chain, a reader lists what a
  method calls and uses in the order of its code, from the `call` nodes
  of its `control_flow` and the `lines` of its links; the body of a
  lambda counts where the lambda is used, the body of a `finally` at its
  last copy. A dispatched call that reaches one method by "Narrowing a
  dispatched call" reaches it for sure.
- `lines` on `reads`, `writes` and `requests` links also places the
  tables, graph data and routines that code uses at a call of a
  template, a client, an entity manager or a session.
- `licenses` of a `library`, and `depends_on` links from the libraries of a
  Maven module to those they need in turn.
- Dependencies of artifacts: a `depends_on` link may also lead from and to
  an `artifact`, and has the `scope`, `optional` and `profiles` of a Maven
  dependency. A `library` with `bundled: false` is one that the artifact
  needs but does not contain.
- Files and environment variables of OTP releases: a file that an Elixir
  or Erlang function reads or writes through the standard library is a
  `dataset` of the technology `file` with `reads` or `writes` links, and
  an environment variable it reads by a constant name is a
  `config_source` of the technology `env`, namespaced by the release's
  name, that the function `requires`.
- Maven modules: the artifact of a module of a Maven project has the
  attribute `maven`, with the module's POM and packaging, whether it was
  built, and the Maven profiles it can be built with.
- "Narrowing a dispatched call": following a chain, a reader may leave
  out the methods with code that a `calls` link with `dispatch: true`
  cannot reach, as the `call` nodes of the caller show it (`receiver`,
  `this`, the `beans` of an injection point, type arguments). Methods
  without code are followed as before.
- `injects` links may carry `points`: the fields and methods of the unit
  that get the other unit's objects injected, each with the classes of
  the objects that arrive there (`beans`) where the analyzer can tell.
  Viewers narrow a call on such a field or method to these classes.
- A source can have parts, such as the artifacts of a project with several
  modules: each is an entry of its own in the snapshot and in the map, with
  the id `<source>/<part>`. Snapshots and maps without parts are unchanged.
- Data flow: the value `tuple`, a fixed group of values that the code
  builds and passes on as one value, in their order, such as a tuple in
  Erlang, Elixir or Python.
- BEAM data flow: the `call` nodes of Erlang and Elixir functions have
  `from`, where each argument comes from, and a call on a module known
  only at run time has `on`, the module; `return` nodes have `value`.
  Constants are integers, atoms and literals of them in tuples and lists
  as the language writes them; strings and other literals stay `…`. The
  example of an OTP release shows them.
- BEAM components: a module that implements the behaviour of an OTP
  process or application (`gen_server`, `GenServer`, `supervisor`,
  `application`, …) or a behaviour of a unit of the map is represented by
  a `component` in the new layer `otp`, with `framework: "beam"`, its
  `behaviours` and `stereotypes` named after them (`gen_server`,
  `analyzer` for `SdmapSdk.Analyzer`). The example of an OTP release
  shows one.
- BEAM calls on a module known only at run time (`module.run(x)`) lead
  to the callback of that name and arity: the only one of the behaviours
  in the map, or else the one of the calling unit's own behaviour. The
  `calls` link has `dispatch: true` and `heuristic: true` (now allowed on
  `calls` links), and the `call` node of the control flow has the new
  fields `dynamic` (the name and arity, also where no callback matches)
  and `heuristic`. The example of an OTP release shows such a call.
- BEAM callbacks: each callback of a behaviour is a `function` with the
  `kind` `callback` (with `optional` and `macro` where they apply), and
  an exported function `implements` the callback of the same name and
  arity of its unit's behaviours, or `overrides` the behaviour's
  function of that name. `behaviour_info/1` has no element. The example
  of an OTP release shows a behaviour.
- Control flow nodes `send` (send signal action) and `receive` (accept
  event action) for Erlang and Elixir, with the guards `message` and
  `after 5000` on the edges out of a `receive`.
- `error` on a `throw` node: the error that the compiler adds where no
  clause or pattern matches (`FunctionClauseError`, `MatchError`, … in
  Elixir; `function_clause`, `badmatch`, … in Erlang).
- Conditions of Erlang and Elixir functions name more values: the
  message of a `receive`, results of calls (`MapServer.status(…)`), parts
  of values (`arg1.id`, `elem(arg1, 0)`) and built-in operations
  (`arg2 * 60`).
- `control_flow` describes the functions of Erlang and Elixir too: calls
  of functions and anonymous functions, `throw` for `raise` and calls of
  `erlang:error`, `exit` and `throw`, guards in the notation of the
  language (`case :ok, :error`), and conditions on the function's
  arguments as `arg1` (`Arg1` in Erlang). No change to the schema.
- The attribute `jpa` of an entity names its associations that cascade
  changes, remove orphans or load with the entity (`associations`). No
  change to the schema.
- `maps` links with `collection` lead from the owner of a Spring Data JDBC
  aggregate to the tables of its parts. No change to the schema.
- Graph databases: technology `neo4j`, whose `dataset`s are the nodes with
  a label (`(:Movie)`) and the relationships of a type (`[:ACTED_IN]`), and
  whose `operation`s are procedures, and the attribute `graph` with their
  properties, identifier and ends, for any graph database.
  `SdmapSpec.Contract.node_address/1` and `relationship_address/1` write
  the addresses.
- `writes` links may have the attribute `via`, as `reads` links do, for
  data that saving or deleting an entity also writes through its
  associations.
- The control flow node `update`: code that only computes and changes
  local variables, where a path would otherwise have no node, such as the
  body of a loop that adds up numbers, with the names of the variables
  it changes (`variables`). Viewers draw such a path as a step.
- A `condition` names the length of an array, such as `i < counts.length`,
  instead of `computed: true`.
- "Attributes of BEAM elements": how an OTP release is in the map. Its
  applications are `library` elements, their modules `unit`s in
  `namespace`s of the library, and their functions and macros
  `function`s, with keys such as `SdmapCore.Build#run/2`, the layers
  `elixir` and `erlang`, and the kinds `module`, `behaviour`,
  `protocol`, `implementation`, `struct`, `exception`, `function` and
  `macro`. A `namespace` may have a `library` as its parent. The `calls`
  links of a function lead to the functions of the map that it calls by
  name. The body of an anonymous function is a `function` of the kind
  `anonymous` and `access: ["private", "synthetic"]`, such as
  `SdmapCore.Build#-run/2-fun-0-/2` named `fn 0 in run/2`, which the function that creates it calls, as a Java
  method calls the body of its lambda; the calls in other functions that
  the compiler generates count as calls of the functions that call them.
  Example: `examples/otp-release-map.json`.
- The link type `depends_on`: a `library` → a `library` that it needs to
  run, such as an OTP application → an application it names in
  `applications`.
- `on` and `from` of `call` and `create` nodes in control flows: the object
  a call is made on and what each parameter is given, as values the code
  proves (the result of a node, a parameter, `this`, a constant, a static
  or instance field, a computed value, or one of several by path), so that
  outputs can tell which value goes into which object, such as the fields
  of an object a builder fills.
- `fluent` of functions: a fluent setter, such as a method of a builder,
  that stores its only parameter in a field, or adds it to a collection
  (`adds`), and returns the object itself, directly or through `self()`.
- `stores` of constructors: the parameters a constructor stores as they
  are in fields of its class, so that outputs can tell which value of a
  `create` goes into which field.
- `value` of `return` nodes in control flows: what the method returns
  there, as `on` and `from` give values.
- `for_each` of `decision` nodes in control flows: the head of a loop over
  the elements of a collection, an iterator or an array, with the loop
  variable, its element type and what the loop goes over, so that outputs
  can show the loop as one step instead of the calls that walk it.
- `this` of `call` nodes in control flows: the call is made on the object
  that runs the method, so that outputs that follow a dispatched call into
  the method of one class show what runs for that class.
- `receiver` of `call` nodes in control flows: the class a dispatched call
  names where that is not the class of the method it resolves to, so that
  outputs show only the methods that objects of that class may run.
- Calls that name a type of a bundled library: the map holds the type, in
  its `library`, with the methods that calls name as inherited ones, so
  that such calls reach the methods of the map that implement them; or
  the class of another source of the map that holds the type.
- The name of a class body of an enum constant is the constant's name.
- `object_errors` of `presents` links: an element shows the validation
  errors of the object as a whole, `all` of them or only the `global`
  ones that belong to no field. A `presents` link may have it instead of
  a field list.
- Matching contracts: a technology whose addresses name the service fully
  may let a contract of unknown namespace (`null`) meet contracts of any
  namespace with the same address, by a `matches` link with the new
  `basis: namespace`; `grpc` does (`SdmapSpec.Contract.open_namespace?/1`).
  A gRPC request whose channel target is not known may so reach any
  service of the map that serves the method.
- `lines` of `requests` links to gRPC operations: the `grpc_java`,
  `grpc_spring` and `spring` analyzers set it at the calls of stub
  methods, so that outputs place a gRPC call among its method's steps.
- [`amqp`](docs/technologies/amqp.md): how a send reaches its queue
  (the routing key through the default exchange).
- [`amqp`](docs/technologies/amqp.md): the setup of AMQP (`setup amqp`)
  with the kinds `template`, `listener_factory` and `interceptor`.
  Producer interceptors intercept templates, which `publishes` links
  name in `clients`; consumer interceptors intercept the listener
  methods of the factory that registers them.
- [`kafka`](docs/technologies/kafka.md): the setup of Kafka (`setup
  kafka`) with the kinds `template`, `listener_factory` and
  `interceptor`. Producer interceptors intercept templates, which
  `publishes` links name in `clients`; consumer interceptors intercept
  the listener methods of the factory that registers them.
- [`http`](docs/technologies/http.md): the setup of HTTP (`setup http`)
  with the kinds `client` and `interceptor`; interceptors link with
  `intercepts` to the clients that register them (`binding:
  registration`) or to every client of their kind (`binding: global`),
  such as OpenFeign clients and their `RequestInterceptor` beans, and
  those that Feign's configuration properties name, after the beans,
  as do those of Spring's `RestTemplateCustomizer` beans.
- "Representation and views": a client that a link names in `clients` is
  in every view that selects one of its layers, so that what intercepts it
  still runs on the calls through it; it shadows nothing there.
- `clients` of `requests` and `publishes` links: the ids of the setup
  components (a gRPC channel, an HTTP client, a message template) that a
  call goes through, sorted, each once. Chain rule 7: leaving code along
  such a link passes the code that intercepts those clients first, then
  that of the contract with `side: out`.
- [`web`](docs/technologies/web.md): an interaction that a script handles
  in the browser, without a request, has the address `script` and the
  name of the function it calls, such as `script confirmDelete`.
- `offers` links may say how the element starts the interaction:
  `event`, `target` and `swap` (constant texts, such as htmx's
  `hx-target`); the schema checks the attributes of `offers` links.
- "Embedded code": the analyzer of a language (type = language, such as
  `js`) reports what it cannot analyze; the analyzer that marks the code
  reports `script_not_analyzed` and `style_not_analyzed` only if the
  build has no analyzer of that language. No diagnostic stays behind for
  code that was analyzed.
- "Attributes of HTML elements": an element with a handler of an event
  that a human causes, such as `onclick`, is a `ui_element` of the kind
  `element`.
- "JavaScript in HTML": what the `js` analyzer reads in event handlers
  (navigations and calls of the page's functions) and reports.
- `presents` links may name `errors`: the fields whose validation errors
  an element shows, such as Thymeleaf's `th:errors`. A `presents` link
  has a non-empty `shows`, `edits` or `errors`.
- "UI flow": where the code that serves an interaction has `views` (such
  as `spring.views`), the `ui` analyzer follows them instead of
  `renders`: each view's `outcome` leads to the screens showing the
  templates of its view name, a redirect or a forward to what the code
  serving its path shows on success, and an error from a check of the
  binding has validation feedback from the backend.
- "Following a chain": from an interaction, after the elements that offer
  it, the chain goes to the classes and data types it `carries`.
- `lifecycle` of `reads` and `writes` links: the specification says that
  an access JPA cascades to the entities its associations reach also
  writes their tables, each with a `lifecycle` of the events cascaded to
  them.
- The attribute `named: true` of a `reads` link with `via`: the query
  names the table itself as well as reaching it through joins, so a
  direct read stays visible next to the joins. The schema requires `via`
  with it.
- "Information" of user interfaces: an `interaction` `carries` the
  `class` or `data_type` whose fields it takes and gives, with the
  attributes `input` and `output` (sorted field paths) instead of `role`,
  and `name`; the new link `presents` leads from a `screen`, `area` or
  `ui_element` to the `class` or `data_type` whose fields it `shows` or
  `edits`. Field paths follow fields as `maps` does, so that a column of a
  table leads back to the interactions and elements that carry or present
  it. `SdmapSpec.Rules` checks the ends, that a link names fields, and the
  order of the paths.
- "Model attributes and views": the members `model` and `views` of the
  `spring` attribute of handler methods of view controllers: the
  attributes of the model with their types and where they come from, and
  the views, redirects and forwards each path returns, with a heuristic
  `outcome` (`ok` or `error`) and the `condition` that tells an error.
- The attribute `entities` of `reads` and `writes` links from code that
  runs as a callback: the entities for whose objects alone it accesses
  the data, such as Hibernate Envers writing an entity's audit table.
  Rule 8 of "Following a chain" follows such a link only where the
  callback runs for one of them.
- The diagnostic code `unresolved_fragment` of user interfaces: an
  included part, such as a template's fragment, that cannot be resolved
  statically or that no document of the artifact defines.
- "UI flow": how the `ui` analyzer derives `leads_to` links from
  `offers`, `requests`, `exposes`, `renders` and `represents`, the outcome
  `unspecified` (a next state known from the code, but not whether it
  follows a success or an error), and the diagnostic `unserved_request`.
- A later analyzer may add diagnostics to a screen or area that an
  earlier one found; they are joined without repeats.
- The configuration member `dialects`: the options of dialects (hooks
  inside the analyzer of their base language, such as Thymeleaf inside
  `html`) and `"enabled": false` to exclude one; dialect types are
  unique.
- The attributes of the `html` analyzer's screens, areas, UI elements,
  interactions and requests, in "Attributes of HTML elements".
- The attribute `via` of `reads` links: how joins of associations reach
  a table, as the root entity of the query and the path of fields from it
  (`entity`, `path`), sorted; `SdmapSpec.Rules` checks the order.
- The attribute `scope` of an `intercepts` link to an `artifact`,
  `library` or `package`: `represented_by` names attributes of a
  component, and the link then stands only for the methods of classes
  that such a component represents (such as the Spring beans in a
  package, `{"represented_by": {"framework": "spring"}}`). Readers apply
  it when they follow a chain. Schema and rules check it.
- The attribute `stage` of an `intercepts` link (`transport`,
  `dispatch`, `invocation`, `handling`): where in the course of a request
  or call the interceptor runs, so that readers nest interceptors from
  the outside in by stage, then by `order`. Without it, `pipeline` is at
  `dispatch` and every other mechanism at `invocation`.
- `scope.methods` of an `intercepts` link to an `artifact`, `library`,
  `package` or `class`: which methods within it the link stands for, by
  their `access` (`access_none`, `access_any`) and whether constructors
  count (`initializers`), such as the methods a Spring proxy reaches.
  Without it, a link still stands for every method within it.
- User interfaces as a contract between the application and a human
  (decision 0023): the concept and contract type `interaction` with the
  realization links `offers` (role `in`, from a `screen`, `area`,
  `ui_element` or `method`) and `uses` (role `out`, such as a UI test),
  and the category `human`; the element types `screen`, `area` and
  `ui_element` with the attribute `ui` (`kind`, `label`, `label_key`,
  `source_order`, `location`, `conditional`, `repeated`); the link
  `includes` from a screen or area to a shared area; the attribute
  `outcomes` of an interaction (`name`, `feedback`, `heuristic`) and the
  link `leads_to` from an interaction to the screen or area that each
  outcome leads to; the attribute `embedded_code`, which marks scripts,
  event attributes and styles by file and position without copying them;
  the attribute `diagnostics` of screens and areas; the layer `ui`; the
  technology `web`, whose address is the request an interaction sends. A
  screen represents its template, and a UI element may `request` an
  operation. Following a chain starts at an interaction (rule 6).
  `SdmapSpec.Rules` checks the new links, orders and placements.
- Cross-cutting behaviour: interceptors, filters, aspects and what a
  framework does for annotations such as `@Transactional` are recorded as
  `intercepts` links from the code that runs to each place where it runs,
  with `phase`, `mechanism`, `binding`, `side`, `event`, `pattern`,
  `order`, `global` and `heuristic`; the list of concerns; the component
  `aspects` of an artifact and the components `aspect <framework>
  <concern>` of interceptors that a framework provides; the element
  attribute `aspect` (`concerns`, `mechanism`) and the layer `aspects`.
  Following a chain passes the code that intercepts a place (rule 7).
  With `mechanism: callback`, `event` is one name or a sorted list of
  names, for code that runs at several events of the same place, such as
  a JPA listener method marked `@PrePersist` and `@PreUpdate`.
- The attribute `lifecycle` of `reads` and `writes` links: the entities
  whose objects an access goes through, with the events it sets off
  (`persist`, `update`, `remove`, `load`), so that readers run their
  callbacks there (chain rule 8). An access without it sets off none.
- `SdmapSpec.Pattern.covers?/3`: whether an HTTP pattern, such as a
  filter's URL pattern, covers every path of an address, so that an
  analyzer can tell an `intercepts` link that surely holds from one that
  holds for some requests only.

- Class attribute `type_parameters`: the names of a generic class's type
  parameters, in their order.
- JPA: join tables, collection tables and foreign keys of to-many fields
  are `maps` links of the owning class, marked `collection: true`; the
  attribute `jpa` of an entity may have `named_queries`.
- The tables of JPA entities in a module (an artifact that applications
  bundle as a library) are in the namespace of each such application.
- `maps` links of JPA entities: a field of `fields` may have
  `declared_in`, the class that declares an inherited field, and the link
  may have `discriminator` (`column`, `value`) in an inheritance
  hierarchy. Each class of a hierarchy has links of its own, to the
  tables its objects are stored in; embedded fields are named by path.
- Link type `derives`: a class derived from another class (UML: an
  abstraction «derive»), such as a Spring Data projection of an entity.
  Its attribute `fields` lists each derived property (`field`) and the
  path of fields it is derived from (`path`); a property computed from
  fields has an entry for each path, with the `expression` as written in
  the source. The entries are sorted by `field`, `path` and
  `expression`; `heuristic: true` when the pairing is by name.
- Control flow: a `call` node may have `arguments`, the number constants
  and class literals the call is given, one entry per parameter (`null`
  for any other value), such as `[null, "4"]` for `flatMap(…, 4)`.

### Removed



- Visibility levels: the configuration has no `visibility` (levels and
  default), no `visibility` per source and no `max_visibility` per output,
  and an element of a map has no `visibility`. Every output shows every
  element. What a reader wants to see is chosen with views. Bundled
  elements of a referenced map keep no level either.

### Changed

- A `control_flow` may say which nodes are copies of the same code in the
  source (`cleanups`), such as a `finally` block. An optional field: maps
  without it stay valid.
- In a `control_flow`, the cases of a Java switch on texts, enums and types
  are named as in the source. The model and the schemas do not change.
- In a `control_flow`, a `throw` has an edge to each handler that may catch
  it, a call that always throws is followed by a `throw`, and one that ends
  the program leads to `final`. The model and the schemas do not change.
- Technology `cli`: the description of picocli and Spring Shell is exact
  about which classes and methods are commands (only those without
  subcommands, also command methods), where options come from
  (superclasses, mixins, all parameters of a Spring Shell method), which
  method exposes a command whose class inherits `call()` (the methods of
  the class that override what it calls, `heuristic: true`), the
  program's name of a Spring Shell application, and that the exposing
  code `requires` the options. No change to the schema.
- `spring.model`: an entry with `source: parameter` is `heuristic` only
  where the analyzer cannot tell whether Spring binds the parameter; the
  name derived from its declared type is certain. No change to the schema.
- The control flow of Erlang and Elixir functions keeps the paths that end
  in an error the compiler adds where no clause or pattern matches, as a
  `throw` with its `error`, instead of leaving them out. Its nodes have a
  `line` only where the BEAM file records one (calls, sends, throws),
  instead of the last line recorded before them.
- **Breaking:** the code element types `package`, `class` and `method` are
  now `namespace`, `unit` and `function`, so that the data model does not
  depend on Java and can hold the code of other languages. What an
  element is in its language is its attribute `kind` (`class`,
  `interface`, … for a unit; `method`, `constructor` or
  `static_initializer` for a Java function, which is new). Element ids
  change with the type. The schema, the rules, the example map and the
  link tables follow.

- `matches` links are found once every analyzer that adds contracts has
  run, before the analyzers that read them; `ui` follows them to the code
  that serves a request instead of comparing address patterns itself.
- Renamed the Mix application `sdm_spec` to `sdmap_spec` and its modules from
  `SdmSpec` to `SdmapSpec`.

- Renamed from SDM to SDMap: the schemas are identified by
  `https://sdmap.io/spec/schemas/0.1/…`, the default directories of the
  configuration are `sdmap/snapshot`, `sdmap/cache` and `sdmap/map`, and
  elements that SDMap itself adds (setup, aspects) have
  `framework: "sdmap"`. Element ids do not change.

- `web` interactions handled by a script: a function that a script of
  the page itself declares has the file that declares it in its address
  (`script <name> in <file>`), so that functions of the same name on
  different pages are different interactions.
- `spring.model`: `source: method` also stands for a `@ModelAttribute`
  method of a `@ControllerAdvice` that applies to the controller, and for
  one that returns nothing and adds attributes to its `Model`.
- `represents`: a `template` or `resource_file` may be the `to` of
  several `represents` links from `area` elements, the fragments of its
  document; every other element still has at most one representer.
- gRPC: the setup kind `descriptors` stands for all generated classes of
  an artifact other than messages: the descriptor classes (`…Proto`) and
  the service classes (`…Grpc`) with their nested stubs and service bases.

- `spring.views`: a path that no error check tells apart is `ok` only if
  it is the method's only view or another path is an error; otherwise
  its `outcome` is the new value `unspecified`, since the method branches
  on something else. A `void` handler that does not write the response
  itself renders the view Spring derives from each constant path of its
  mapping.
- Local names: the message key of a label (`label_key`) comes after a
  field binding and before the constant label, since it stays when the
  text changes.
- Local names of siblings that would be the same: the first keeps it,
  each later one gets its number among the siblings of that name, from 2,
  in parentheses (`button save (2)`), so that a new sibling of another
  name changes no key.
- `intercepts` links may lead from a `method` (the code that runs) and to
  a method, a container (artifact, library, package, class, component)
  for every method within it, or a contract other than a `config_source`
  (with `side`); before, only from a `component` to a `component`. Maps
  with gRPC interceptors stay valid.
- Following a chain: a `data` contract that code writes no longer ends the
  chain if a `trigger` stands for data arriving there (same technology,
  namespace and address, or joined by `matches`); the chain goes on to
  the code that handles it. From a contract, the chain also goes to code
  of contracts that a `matches` link joins it with.
- Technology `http`: a segment `**` or a rest capture such as `{*path}`
  is written `**`, and repeated `*` or `**` become one
  (`SdmapSpec.Contract.http_address/2`). Before, `{*path}` became `{}`.
- `overrides` is split in two: a method `implements` a method without code
  (an abstract method, or an interface method without a default) and
  `overrides` a method with code (a concrete or default method). Both
  lead to the nearest methods, may carry `via`, and are followed
  backwards from a call marked `dispatch: true`. A map that still
  describes implementations as `overrides` stays valid.
- gRPC messages: a field's `label` is `required` for a required proto2
  field, and in Java a message's or enum's `data_type` names the
  generated class in its attribute `java` (`class`).
- Representation and views, rule 2: says outright that an element's own
  shadower comes before its ancestors' (a method represented by a setup
  component, in a class represented by a bean). The rule is unchanged.
- gRPC service component: it represents the bean of the class (the
  component that represents the class), if there is one, else the class,
  instead of the methods that implement gRPC methods. A view of the gRPC
  level then shows one box per service, not a service box beside a bean of
  the same class.
- gRPC setup: `resolved_from` of a setup component names the member it
  resolved (such as `port` or `target`) as `part`.
- `SdmapSpec.CanonicalJson` encodes about ten times faster, with the same
  bytes and errors: it builds the JSON Pointer of a value only for an
  error, and writes strings without special characters as they are.

### Added

- Step kind `proceed` of a control flow: where code that intercepts goes on
  to what it intercepts.

- `proceeds` of an `intercepts` link (`possible` or `never`): whether the
  code goes on to what it intercepts, where it does not always. "Following
  a chain" says what runs behind it. Maps without it stay valid.

- A value of a data flow may be an object of a known `class` that the
  method does not create itself, in `objects`. "Calls by reflection" tells
  which code such calls run.
- `http` operations may carry `http.variables`: the path variables in
  the order of the `{}` of the address, with `name` and `type`
  (`integer`, `number`, `boolean`, `uuid`, `text`).
  `SdmapSpec.Pattern.variables_fit?/2` tells whether constant path segments
  fit them; contracts whose segments do not fit are not matched.
- Link `reads_resource`: method → `resource_file` of its artifact that it
  reads from the classpath (structural, not a realization, since the
  file is part of the artifact and no interface to another system).
- The attribute `lines` is also allowed on `reads`, `writes` and
  `reads_resource` links.

- `SdmapSpec.Pattern.contract_paths/1`: the address patterns that a
  contract element stands for when contracts are matched (for `file`, the
  folder with its `file.patterns`; for `http`, the address).

- Matching contracts: a technology may define address patterns, with `{}`
  for a value of the code or a template variable, `*` and `?` for glob
  wildcards and `**` for any number of segments; the technology defines
  what each stands for. Two
  contracts whose patterns overlap, of the same technology and namespace
  and of the same concept (or `data` and `trigger`), are joined by a
  `matches` link (from the smaller element id, `heuristic: true`, `basis`
  `pattern` or `suffix`). `SdmapSpec.Pattern` implements the patterns of
  `file` and `http` and decides exactly whether two of them overlap. The
  validator checks the ends, direction and kinds of `matches` links.
- Technology `file` also implements the concepts `data` (`dataset`: a file
  or a folder of files that code reads or writes) and `trigger` (a file
  arriving in a folder). Its namespace for them is the storage, `null` if
  not known; its address is the canonical path pattern, a folder's file
  name patterns are in `file.patterns`, and paths match by `pattern` or,
  for storage mounted under different paths, by `suffix`.
- Technology `http`: operations match by `pattern` (same method or `ANY`,
  overlapping paths).
- Inferences of the kind `match` (exactly two elements): how likely two
  contracts that a `matches` link joins meet at run time.

- Inferences: a map may hold estimates apart from its facts, in the
  optional members `inferencers` (each with `type`, `version` and
  `status` `ran` or `failed`, sorted by type) and `inferences` (each with
  a content-derived `id`, `kind` `similar` or `family`, sorted
  `elements`, an integer `value` from 0 to 100, `method`, `model` and
  `attributes`, sorted by id). `SdmapSpec.Id.inference_id/3` computes the
  id; the validator checks ids, order and that the elements exist. A map
  without inferencers has neither member and is unchanged.
- Configuration: optional `inferencers`, as `analyzers` (`type`,
  `enabled`, `options`); only the listed ones run.
- Link type `copies`: a `class` → `class` that code copies field values
  into, with the required attribute `fields` (pairs of `from` and `to`
  fields, and `via`, the method that converts the value, if any; sorted)
  and `methods` (the methods that copy them; sorted). The schema checks
  the attributes, the validator that the link leads from a class to a
  class and that both lists are sorted.
- `maps` links may carry the attribute `fields`: each mapped field of the
  class and its column, as `field` and `column`, sorted.
- `SdmapSpec.Contract.category/1`: the category of a concept for readers
  that group contracts coarser than by concept: `data`, `control` (call,
  message, trigger) or `configuration`. The data model does not change.

- Java: a field's `generic_type`, a method's `generic_parameters` and
  `generic_returns`, the declared types with their type arguments from
  generic signatures, each only where it differs from the erased type;
  and a method's `parameter_names`, where the class file names every
  parameter.

- The technology `spring_event` (concept `message`, contract type
  `channel`): Spring application events. The namespace is the application
  (as for `sql`), the address the event class; a listener listens on the
  channel of its event type and of every subtype the map knows.

- `listens` link attributes that say when a listener runs:
  `synchronous: true` (in the sender's thread, before sending returns),
  `phase` (such as `after_commit`) and `condition` (as written, not
  evaluated).

- The `implements` link attribute `lambda: true`: the method that a lambda
  or method reference calls implements the interface method, although name
  and descriptor may differ. Only `implements` links carry it, without
  `via`. See "Overriding and implementing" in the data model.

- The `method` attribute `inherited`: a method that a class of the map
  inherits from a type outside it, with the types it may come from, so
  that calls of it and the methods that override or implement it can be
  linked. See "Overriding and implementing" in the data model.

- Element type `data_type`: a data structure that an interface
  description defines, such as a Protocol Buffers message or enum; it
  represents the code generated for it.
- Link types `carries` (`operation` → `data_type`, with `role` `request`
  or `response`) and `intercepts` (`component` → `component`, with
  `global` and `order`), with rules for their element types.
- Setup components: `setup` per artifact and `setup <technology>` below
  it, with fixed keys, for the code that builds servers, channels,
  clients and interceptors; their parts carry `setup.kind`.
- Technology `grpc`: abstractions for services (`component` with
  `framework: "grpc"`), the setup kinds `server`, `channel`, `stub`,
  `interceptor` and `descriptors`, and messages as `data_type` with
  `carries` links from operations.
- Layers `grpc` and `setup` in the list of layers in use.
- The attribute `lines` of `requests` and `publishes` links: the sorted
  source lines of the calls that make the request or send the message,
  which place the use in the method's `control_flow`. The schema checks
  its items and the rules that it is sorted.

- The technology `grpc`: gRPC methods, in any language, as `operation`
  contracts with the address `package.Service/Method`, the namespace of
  the serving service (a client takes the host of its channel target),
  and the attribute `grpc` (`service`, `method`, `streaming`).
  `SdmapSpec.Contract.grpc_address/2` gives the address and
  `SdmapSpec.Contract.grpc_namespace/1` the host of a channel target.
- The technology `java`: the public API of Java code, as `operation`
  contracts with the address `class#method(descriptor)`, the namespace
  `group:artifact`, and the attribute `java` (`class`, `method`,
  `descriptor`, `access`, `static`, `deprecated`, `exported`). A map's
  exposed contracts are those of other technologies, or its `java`
  contracts if it has no others (`SdmapSpec.Contract.exposed/2`), so that
  an application lists its endpoints and a library its API.
  `SdmapSpec.Contract.java_address/3` gives the canonical address.
- A `call` node of a `control_flow` names the method the call resolves to,
  as the `calls` link does, and may carry `dispatch: true` like that link.
- "Following a chain" goes on from a `calls` link with `dispatch: true` to
  every method that overrides the called method.
- The link type `overrides`: a method overrides or implements another
  one, linked to the nearest methods only, with the attribute `via` where a
  class implements an interface method with a method it inherits. The
  rules check that it joins two different methods and that `via` is
  sorted. The schema validator supports `allOf`.
- `calls` links lead to the method the call resolves to, as the runtime
  resolves it (for Java, including default methods of interfaces), and may
  carry the attribute `dispatch: true` for calls that may reach an
  overriding method at run time. The schema checks the attributes `order`
  and `dispatch` of `calls` links.
- The `spring` analyzer's links for Spring Data and Spring JDBC (`reads`,
  `writes`, `requests` to `sql` contracts) are specified.
- The attribute `control_flow` of `method`: the control flow of the method
  as a graph in the terms of a UML activity (nodes for calls, object
  creation, reads and writes of fields, decisions, merges, throws and
  returns; guarded edges; exception regions), with its schema in
  `map.schema.json` and the rules that its edges and regions point at its
  nodes.
- Technology `sql` also covers the concept `call`: a stored function or
  procedure is an `operation`, overloads included, exposed by the new
  element type `db_routine`, which `reads` and `writes` tables. The
  attributes of the `flyway` analyzer's elements are specified.
- Link type `maps`: from a `class` to the `dataset` an object-relational
  mapper maps it to (structural); `SdmapSpec.Rules` checks its ends. The
  attributes of the `jpa` analyzer are specified.
- The coordinates of an `artifact` can also come from Spring Boot's
  `META-INF/build-info.properties`.

- Requirements on the environment: the concept `configuration` with the
  contract type `config_source` and the technologies `env`,
  `jvm_property`, `argument` and `file`; the realization links `requires`
  (role `out`) and `provides` (role `in`); the link `binds` from a
  `config_property` to the sources it can be bound from; the
  `config_property` attributes `required` and `secret`. The schema and `SdmapSpec.Contract` know them, and
  `SdmapSpec.Rules` checks `binds` links.

- Technology `kafka`: the namespace is the cluster, the sorted host names
  of its bootstrap servers; the address is the topic after placeholders
  are resolved.

- Technology `http`: the requesting side's namespace is the host of the
  requested URL; requested paths include the base URL's path, served
  paths the deployment's prefixes. `SdmapSpec.ConfigValue.url/1` keeps only
  scheme, host, port and path of a URL.

- Configuration values: analyzers may derive a contract's address or
  namespace from configuration values but never record the values; the
  values of secret keys (last segment containing `password`, `passwd`,
  `secret`, `token`, `key`, `credentials` or `private`) and values flagged
  as secrets are never used; URLs lose user info, query and fragment;
  placeholders resolve with defaults up to a depth of 8; one contract per
  profile value. Contracts record the configuration values used in the
  new attribute `resolved_from`. Reference code `SdmapSpec.ConfigValue`.
- Class attributes `generic_super` and `generic_interfaces`: the super
  class and interfaces with type arguments, from the generic signature.

- Interaction concepts and contracts: the concepts `call`, `message`,
  `data` and `trigger`; the contract types `operation`, `channel`,
  `dataset` and `trigger`, each with the attribute `contract` (`concept`,
  `technology`, `namespace`, `address` and the source-independent contract
  `id`); realization links with a role (`in`: `exposes`, `listens`,
  `reads`, `handles`; `out`: `requests`, `publishes`, `writes`), the new
  link types `publishes`, `reads`, `writes` and `handles`; the rule for
  following a chain of interactions; and the technologies `http`, `kafka`,
  `amqp`, `jms`, `sql` and `schedule` with their canonical addresses
  (`docs/technologies/`). Reference implementation `SdmapSpec.Contract`.

- `property` attribute of a `method`: marks a plain getter (`"access":
  "read"`) or setter (`"access": "write"`) of a field of its own class,
  found by what the method does, not by its name.
- Configuration: optional `cache`, the directory of the map cache (default
  `sdmap/cache`); it must not contain or be contained in the snapshot path or
  an output path.

- Identity and realization: `represents` says that an element is the same
  thing as another one at a higher level; `exposes`, `listens`, `requests`
  and `schedules` say that a method realizes a contract (an endpoint, a
  channel, a remote endpoint, a job), which is never shadowed. Levels: a
  viewer may show a representing element at its own level (its contracts
  and public operations) or at the levels below it, down its chain.
- Initial project skeleton.
- Specification 0.1.0 (draft): data model of the map with element and link
  types, layers, visibility and containment; snapshot manifest with
  provenance and acquisition modes; project configuration.
- References between maps: how a referenced map is identified and matched to
  a `library` element (purl and SHA-256), the `map` attribute of the
  library, and the `reference` and `bundle` modes with the `origin`
  attribute of bundled elements.
- `config_property` elements also come from YAML configuration files
  (`application.yml`); their profile is `default` as for
  `application.properties`.
- The map lists the analyzers of the build with their plugin version and
  status (`ran`, `failed`, `skipped`, `excluded`, `not_applicable`), in the
  new required member `analyzers`. The configuration can disable an
  analyzer with `"enabled": false`.
- `exposes` links found by a heuristic, such as those of functional
  routes, carry `heuristic: true`.
- Element types `message_channel` (a channel of a messaging system that
  the artifact listens on) and `remote_endpoint` (an HTTP endpoint of
  another service that the artifact requests), link types `listens` and
  `requests`, layers `messaging` and `clients`, and the `spring` method
  roles `listener` and `client`.
- The `spring` stereotype `xml_bean` for classes declared as beans in Spring
  XML files.
- Layout `ear` of `artifact` elements; the modules of an EAR are `library`
  elements.
- Keys of `template` and `resource_file` elements for files of a web
  application outside the classpath: `/` and the file's path in the WAR.
- The configuration's `analyzers` is optional: analyzers start on their own
  when they apply, and the map lists every analyzer SDMap knew for the build.
- Attribute `spring_boot_version` of `artifact` elements (from the JAR's
  manifest), and the attribute `spring` that the `spring` analyzer adds to
  artifacts (`libraries`, `classes`).
- JSON Schemas for the map, the snapshot manifest and the configuration, with
  an example of each.
- Reference code: canonical JSON encoding (`SdmapSpec.CanonicalJson`),
  content-derived identifiers (`SdmapSpec.Id`), a validator for the JSON Schema
  subset the schemas use (`SdmapSpec.Schema`), the rules schemas cannot express
  (`SdmapSpec.Rules`), and `SdmapSpec.validate/2`.
- Attributes of Java elements (`artifact`, `library`, `package`, `class`,
  `method`).
- Attributes of Spring elements (`http_endpoint`, `config_property`,
  `db_table`, `template`, `scheduled_job`, `resource_file`), the `spring`
  attribute on Java elements, and the link attribute `heuristic`.
- The link attribute `order` of `calls` links: the rank of a call among the
  calls of the same method, by first occurrence in its code.
- The layers and attributes of an element can come from several analyzers;
  later analyzers only add to them. The map format is unchanged.
- Element type `component` (a unit a framework manages, such as a Spring
  bean) and link type `represents`, with the rules of shadowing: in a view,
  a representing element hides what it represents, and links of hidden
  elements move to it. Representers can form chains (a gRPC service
  represents a Spring bean, which represents a class), without circles; the
  highest abstraction in a view wins. An output renders a representing
  element only if it renders everything that element represents.
- Configuration: optional `views` (name, layers, `abstractions`: `"all"`,
  `"none"` or a list of layers), with default views `augmented` (all
  abstractions, first) and `code` (none).

### Changed

- Technology `sql`: the namespace is the application that uses the
  database (for a Java artifact its Maven `group:artifact`), no longer the
  data source, so that the databases of different applications never
  meet in one contract.
- The contract element types are renamed before the first release, so
  that a type names a concept and not a technology. Migration:

  | Before | Now |
  |---|---|
  | `http_endpoint` (attributes `http_method`, `path`, `produces`, `consumes`) | `operation`, technology `http` (attribute `http`: `method`, `path`, `produces`, `consumes`) |
  | `remote_endpoint` (attributes `service`, `http_method`, `path`) | `operation`, technology `http` (attribute `http`: `method`, `path`, `service`) |
  | `message_channel` (attributes `system`, `name`) | `channel`, technology `kafka`, `amqp` (was `rabbitmq`) or `jms` (attribute `topic`, `queue` or `destination`) |
  | `db_table`, one per schema file | `dataset`, technology `sql`, one per table (attribute `sql`) |
  | `scheduled_job`, one per schedule of a method, and link `schedules` (job → method) | `trigger`, technology `schedule`, one per schedule, and link `handles` (method → trigger) |

  Contract keys are technology, namespace and address (see "Contract
  elements"), so contract element ids change.
