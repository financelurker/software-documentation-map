<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: CC-BY-4.0
-->

# Data model

A **map** describes one artifact or release as a graph: **elements** (things
such as a class or an HTTP endpoint) and **links** between them (such as one
method calling another). A map also names the **sources** it was built from.

```json
{
  "spec_version": "0.1.0",
  "name": "Spring PetClinic",
  "sources": [ ... ],
  "analyzers": [ ... ],
  "elements": [ ... ],
  "links": [ ... ]
}
```

A map may also hold estimates, apart from these facts (see
[Inferences](#inferences)).

## Sources

Each source entry names a source of the project configuration and records how
it was acquired:

| Member | Meaning |
|---|---|
| `id` | The source's id from the configuration; for a [part of a source](snapshots.md#sources-with-parts), followed by `/` and the name of the part, such as `shop/shop-core` |
| `type` | The connector type, for example `jar`; for a part, the type it was delivered as |
| `mode` | `frozen`, `pinned` or `refreshed` (see [Snapshots](snapshots.md)) |
| `snapshot` | The [value id](encoding-and-ids.md#identifiers) of the source's entry in the snapshot manifest |

## Analyzers

Each analyzer entry records an analyzer that SDMap knew for the build (every
analyzer of the plugins it was run with) and what became of it, so that a
reader can tell an analyzer that found nothing from one that did not run.
Entries are sorted by `type`.

| Member | Meaning |
|---|---|
| `type` | The analyzer type, for example `spring` |
| `version` | The version of the plugin that provides the analyzer |
| `status` | `ran`: it ran and its result is in the map. `failed`: it ran, but failed or returned an invalid result, which was left out. `skipped`: it could not run, because an analyzer it requires is missing or did not run. `excluded`: the configuration disabled it (`"enabled": false`). `not_applicable`: it was available and not listed in the configuration, and did not apply to the input (or an analyzer it requires did not run). |

## Elements

| Member | Meaning |
|---|---|
| `id` | The [element id](encoding-and-ids.md#identifiers) of `type`, `source` and `key` |
| `type` | One of the element types below |
| `key` | The natural key of the element within its source and type, for example the fully qualified name of a class |
| `name` | A short display name |
| `source` | The id of the source the element comes from |
| `parent` | The id of the element that contains it, or `null` |
| `layers` | The [layers](#layers) the element belongs to, sorted |
| `attributes` | Further facts, as a JSON object (see below) |

### Containment and zoom levels

`parent` forms a tree (a forest, if there are several roots). Tools use it to
show the map at different levels of detail: a viewer that zooms out shows
parents, and one that zooms in shows their children. A chain of parents never
leads in a circle.

### Element types

| Type | What it is | Typical parent |
|---|---|---|
| `artifact` | A shippable artifact, such as a JAR | none |
| `library` | An artifact contained in another one, such as a JAR in `BOOT-INF/lib/`, a module of an EAR or an application of an OTP release; or, with `bundled: false`, one that it needs but does not contain | `artifact` |
| `namespace` | A namespace of code units, such as a Java package (see [Code elements](#code-elements)) | `artifact`, or the `library` that holds it |
| `unit` | A unit of code, such as a Java class, interface, enum, record or annotation type; its `kind` says which | `namespace` |
| `function` | Something code can call, such as a Java method or constructor; its `kind` says which | `unit` |
| `config_property` | A configuration key the artifact defines or reads | `artifact` |
| `template` | A view template contained in the artifact; it [represents](#representation-and-views) the `resource_file` of its file | `artifact` |
| `resource_file` | A file contained in the artifact, such as a file in the classpath of a JAR or in the `priv/` folder of an OTP application; its attribute `path` is the file's path in its source, by which analyzers read it | `artifact`, or the `library` that holds it |
| `component` | A unit of the application that a framework manages, such as a Spring bean; it [represents](#representation-and-views) the code it is made of | `artifact` |
| `operation` | A [contract](#interaction-concepts-and-contracts) of the concept `call`: something code calls and gets an answer from, such as an HTTP method and path, served or requested by the artifact | `artifact` |
| `channel` | A contract of the concept `message`: a channel of a messaging system, such as a Kafka topic or a JMS queue | `artifact` |
| `dataset` | A contract of the concept `data`: stored data, such as a database table, the nodes or relationships of a kind in a graph database, a file or a folder of files | `artifact` |
| `trigger` | A contract of the concept `trigger`: something outside the code that starts it, such as a schedule, a file arriving in a folder or the start of the application | `artifact` |
| `db_routine` | A function or procedure stored in a database, as code: it `exposes` the `operation` through which it is called and `reads` and `writes` the tables its body uses | `artifact` |
| `config_source` | A contract of the concept `configuration`: a way in which the environment gives the artifact a configuration value, such as an environment variable or a file | `artifact` |
| `data_type` | A data structure that an interface description defines, such as a Protocol Buffers message or enum or a [JSON schema](#data-types-of-json-schemas) (later also OpenAPI); it [represents](#representation-and-views) the code generated for it, and contracts [carry](#links) it | `artifact` |
| `interaction` | A contract of the concept `interaction`: something a human can do with the application, such as "save owner" or "view owner details" (see [User interfaces](#user-interfaces)) | `artifact` |
| `screen` | A place of a user interface that a human is on, such as a web page, a window, a dialog or a terminal screen; a state of the [flow](#flow) | `artifact`, or the `library` that holds its document |
| `area` | A part of a screen, such as a form, a navigation bar, a menu or a wizard step; an area that several screens [include](#structure) is shared | `screen`, `area`, or, if shared, `artifact` or the `library` that holds its document |
| `ui_element` | An element of a screen or area, such as a button, a link, an input field or a key binding | `screen` or `area` |

The attributes of each type are specified together with the first analyzer
that produces them; see [Attributes of Java elements](#attributes-of-java-elements)
for the first ones. Attributes without a value are left out.

The layers and attributes of one element can come from several analyzers:
one analyzer finds the element, and later ones MAY add layers and
attributes to it, for example a framework analyzer that marks a class
found by a language analyzer. Later analyzers only add: they never change
or remove a layer or an attribute value that is already there. The
attribute tables in this specification name, for each attribute, the
analyzer that adds it when it is not the one that finds the element.

Attributes are facts for a reader, and a viewer that shows the details of
an element SHOULD show all of them, also those it does not know, so that a
new analyzer needs no new viewer. A few are **internal**: they hold data
for tools to work with, which a viewer draws in a way of its own or leaves
out. These are `containers`, `control_flow`, `descriptor`, `diagnostics`,
`embedded_code`, `fluent`, `parameter_annotations`, `property`, `steps`
and `stores` (`$defs/internal_attributes` in the schema).

#### Attributes for viewers

A viewer knows no technology by name. What it cannot tell from the types
of elements and the members of a contract, analyzers say with these
attributes. All are optional.

| Attribute | On | Meaning |
|---|---|---|
| `shape` | `dataset` | `table`: rows with the same columns. The attribute named after the technology then has the members `columns` (each with `name` and `type`), `primary_key`, `references` (names of other tables) and `schema_file`, as far as they are known, as [`sql`](technologies/sql.md) defines them. |
| `short_name` | `operation` | The operation without the package of its service, such as `Greeter/Chat` for the address `io.sdmap.greeter.v1.Greeter/Chat`. It is the `name` of the operation where an analyzer names it short, and it marks the operations that a viewer shows as one when they have one technology and address in several namespaces. |
| `shown_in` | `operation`, `data_type`, `library`, `component` | The name of the group in which to show the element, together with the others that have the same: the interface of an operation (`gRPC API`), the package of a data type (`JSON schemas`) or a library (`Erlang/OTP and Elixir`), the frame of a component that serves a technology (`gRPC`). Without it, a viewer makes a name of the technology. |

A method whose call makes a request says so in the attribute of the
technology, as [`grpc`](technologies/grpc.md) does: `role: "stub"` with the
`address` of the operation, or on the caller `requests`, each with `stub`
(the class) and `address`.

### Code elements

The code of a map is in three element types that do not depend on a
language: a `namespace` holds `unit`s, and a `unit` holds `function`s
(and nested `unit`s). The attribute `kind` of a unit or a function says
what it is in its language, such as `class` or `interface` for a Java
unit and `method` or `constructor` for a Java function. The language is
a [layer](#layers) of the element, such as `java`. Keys and further
attributes are specified per language: see [Attributes of Java
elements](#attributes-of-java-elements) and [Attributes of BEAM
elements](#attributes-of-beam-elements).

### Attributes of Java elements

Class names are binary names in dotted form, such as
`com.example.Owner$Status`. Types are written as in Java source, such as
`java.lang.String[]` or `int`. Annotations are objects
`{"type": <class name>, "values": {<name>: <value>}}`, where a value is a
string, integer, boolean, array, annotation, `{"enum": <class>, "constant":
<name>}` or `{"class": <type>}`; floating point values are written as
strings, as are integers beyond the range of attribute values.

| Type | Key | Attributes |
|---|---|---|
| `artifact` | `artifact` | `sha256`, `size`, `layout` (`spring-boot`, `war`, `ear` or `plain`), `purl`, `group`, `artifact`, `version` (from its `pom.properties`, or else from Spring Boot's `META-INF/build-info.properties`), `main_class`, `start_class`, `spring_boot_version` (from the manifest), `containers` |
| `library` | its purl, or `path:` and its path in the artifact | `path`, `sha256`, `size`, `purl`, `group`, `artifact`, `version`; `bundled: false`, without `path`, `sha256` and `size`, if the artifact needs the library but does not contain it; `licenses`, as its POM names them, each with a `name`, a `url` or both; `map` if a map of it is referenced (see [References between maps](map-references.md)) |
| `namespace` | the package name, or `(default package)` | `annotations` (from `package-info`) |
| `unit` | the class name | `kind` (`class`, `interface`, `enum`, `record`, `annotation`), `access`, `super`, `interfaces`, `type_parameters`, `generic_super`, `generic_interfaces`, `annotations`, `source_file`, `major_version`, `fields` (each with `name`, `type`, `generic_type`, `access`, `annotations`, and `objects` where known, see below), `stored_as` |
| `function` | class name, `#`, method name and descriptor, such as `com.example.Owner#name()Ljava/lang/String;` | `kind` (`method`, `constructor`, `static_initializer`), `descriptor`, `parameters`, `returns`, `generic_parameters`, `generic_returns`, `parameter_names`, `access`, `annotations`, `parameter_annotations`, `property`, `control_flow`, `steps`, `inherited` |
| `resource_file` | the file's path below the classpath root (`BOOT-INF/classes/`, `WEB-INF/classes/` or the root of a plain JAR), such as `templates/owners/details.html`; for a file of a web application outside `WEB-INF/classes/`, `WEB-INF/lib/` and `META-INF/`, `/` and its path in the WAR, such as `/WEB-INF/views/owners.jsp`. Every file but class files, `META-INF/maven/` and the manifest; none in an EAR, whose files are in its modules | `path` (the full path in the JAR), `size`, `sha256`, `media_type`; layer `resources` |

`access` lists the Java modifiers that apply, sorted, such as
`["final", "public"]`. A nested class's parent is its outer class. Its
name is the part of its key after the outer class's, such as `Entry` for
`com.example.Outer$Entry`; for the class body of an enum constant (such
as `com.example.Op$1`), it is the constant's name (`ADD`).

`inherited` marks a method that a class of the map inherits from a type
outside the map, such as a library or the JDK, and that the map holds
because code calls it through that class (see [Overriding and
implementing](#overriding-and-implementing)). It lists the outside types
that may declare it, sorted as described there. Such a method has no
`access`, `annotations` or `control_flow`: its code is not in the map.

`generic_super` and `generic_interfaces` are the super class and the
interfaces with their type arguments, from the class's generic signature,
such as `org.springframework.data.repository.CrudRepository<com.example.Owner,
java.lang.Long>`. Type variables are written by name, wildcards as `?`,
`? extends X` and `? super X`, and the type arguments of a nested class
follow the class they belong to (`com.example.Outer<T>$Inner<U>`). Each is
set only where it differs from `super` or `interfaces`; `generic_interfaces`
lists all interfaces, in the order of `interfaces`.

`type_parameters` names a generic class's type parameters in their order,
such as `["T", "ID"]` for `interface BaseRepository<T, ID>`. It is set only
for generic classes; their bounds are left out.

In the same way, a field's `generic_type`, and a method's
`generic_parameters` and `generic_returns`, are the declared types with
their type arguments, such as `java.util.List<com.example.Pet>`, from the
generic signature of the field or method; each is set only where it
differs from `type`, `parameters` or `returns`. `generic_parameters` lists
all parameters, in the order of `parameters`, and is left out where the
signature does not name every parameter (javac leaves out the parameters
it adds to the constructor of an inner class or enum). These are the
declared types; which types a call passes is not part of them.

`containers` of an `artifact` says what the generic types that its code
names in these attributes hold, by the name of the type, so that viewers
can tell that a `java.util.List<com.example.Pet>` refers to many `Pet`s
and need to know no type of a language or library:

```json
"containers": {
  "java.util.List": {"holds": "many"},
  "java.util.Map": {"holds": "many", "argument": 1},
  "java.util.Optional": {"holds": "optional"},
  "java.util.concurrent.Future": {"holds": "one"}
}
```

`holds` is `many` (any number of values), `optional` (at most one) or
`one`: the type only wraps a value, now or later, and says nothing about
how many there are. `argument` is the number, from 0, of the type argument
that is held; without it, it is the first. Each analyzer adds the types of
its own technology that the code uses. A type that is not listed is
no container that an analyzer knows. A `library` whose code is in the map
from a referenced map has the `containers` of that map's artifact.

`stored_as` of a `unit` says that a database holds its objects: `entity`
if each is stored on its own, with an identity (a JPA entity, a node of a
graph database), `embedded` if it is stored only as a part of others (a
JPA embeddable). It is set by the analyzer of the technology that stores
them, whether annotations or mapping files say so. A class that is both,
in different databases, is an `entity`. Classes that hold the properties
of a graph's relationships are neither.

`parameter_names` are the names of a method's parameters, in the order of
`parameters`, where the class file names every one of them: compiled
with `-parameters`, or with debug information. Otherwise it is left out;
viewers show the types alone and never make up names such as `arg0`.

`property` marks a plain accessor of a field of the method's own class:
`{"name": <field>, "access": "read"}` for a getter, such as a record
component's accessor, and `{"name": <field>, "access": "write"}` for a
setter. It is set by what the method does, not by its name: an instance
method whose whole body returns the field, or stores its only parameter in
the field and returns nothing, with matching types. A getter that computes
its value, or a setter that does more, has no `property`. Viewers show
accessors as the state of the class rather than as its behaviour.

`fluent` marks a fluent setter, as the methods of a builder are:
`{"name": <field>}` for an instance method that stores its only parameter
in the field of its own class and returns the object itself (`this`),
typed as its own class. It is no `property`, since it returns a value.
The object itself may also be returned through a method without
parameters called on it (`return self();`), if every method of the map
that can run for that call returns `this`. `{"name": <field>, "adds":
true}` marks a method that adds its only parameter to the collection in
the field, creating it first if it is `null`, and returns `this`: it adds
one element rather than setting the field.

`stores` lists, for a constructor, the parameters it stores as they are in
fields of its own class: `{"parameter": <index from 0>, "name": <field>}`,
sorted. A parameter the constructor only uses, changes first or passes on
is not listed.

#### Control flow

`control_flow` is the control flow of a method or function with code, as
a graph in the terms of a UML activity, so that viewers can draw it as an
activity diagram. It holds:

- `nodes`: the steps of the method in the order of the code. A node is
  named by its place in this list, starting at `0`. Each has a `kind`:

  | Kind | UML | Further fields |
  |---|---|---|
  | `initial` | initial node; always the first node | |
  | `final` | activity final node; the last node, unless the graph is truncated | |
  | `call` | call behavior action | `method`: the key of the method or function the call resolves to, as for `calls` links; `lambda: true` for the body of a lambda, method reference or anonymous function, and then `runs`, the number of the node where it runs, if that is not the first that uses it, or `kept: true` if nothing in the method is known to run it (see [Lambdas](#lambdas)); `constructor: true` if the method is a constructor, called on an object that another node creates (`super(…)`, `this(…)`) or referred to (`Item::new`); `dispatch: true` if the method's `calls` link to it has `dispatch: true`, and then `receiver`, the class the code names, where that is not the class of the method: the object is of that class or below it, so only methods there can run; `heuristic: true` if the analyzer pairs the call with the method by name; `dynamic`: the name and arity (`run/2`) of a call in Erlang or Elixir on a module known only at run time, with `method` only where the call has a link (see [Attributes of BEAM elements](#attributes-of-beam-elements)); `this: true` if the call is made on the object that runs the method (`this`), where the code shows it plainly, so that a dispatched call runs the method of that object's class; `handed`: the keys of the methods that the call hands to code outside the map, sorted (see [Objects handed to code outside the map](#objects-handed-to-code-outside-the-map)); `parallel` and `waits_for` (see [Code that runs in parallel](#code-that-runs-in-parallel)); `arguments` (see below); `on` and `from` (see [Data flow](#data-flow-of-calls)); `indirect: true` if the call runs code chosen only at run time, such as by reflection, unless the code names it plainly (see [Calls by reflection](#calls-by-reflection)); `standard_library: true` if the method belongs to the standard library of the language, such as the packages below `java`; `plain_result: true` (see [Plain values](#plain-values)); `objects` and `receives` (see [Data flow](#data-flow-of-calls)); `text`, for a reference to a named function: how the language writes it (`&Repo.save/1`) |
  | `create` | create object action | `class`; `method`: the constructor, if known; `parallel` and `waits_for` (see [Code that runs in parallel](#code-that-runs-in-parallel)); `from` and `objects` (see [Data flow](#data-flow-of-calls)) |
  | `read`, `write` | read and add structural feature value action: data flow from or to a field of an instance | `class`, `field`; on a `write`, `value`: what it stores, if known (see [Data flow](#data-flow-of-calls)) |
  | `update` | opaque action: code that only computes and changes local variables, where a path would otherwise have no node (see below) | `variables`: the names of the local variables it changes, where the code names them |
  | `decision` | decision node | `condition`, or `computed: true`; `for_each` at the head of a loop over elements (see below) |
  | `merge` | merge node, where flows join, such as the head of a loop | |
  | `throw` | raise exception action: a `throw`, the exception of a call that always throws, right after that call, or in Erlang and Elixir a `raise` or a call of `erlang:error`, `exit` or `throw` | `error`: the error that the compiler adds where no clause or pattern matches, in Elixir the exception (`FunctionClauseError`, `MatchError`, `CaseClauseError`, `WithClauseError`, …), in Erlang the reason (`function_clause`, `badmatch`, `case_clause`, `if_clause`, …) |
  | `return` | the end of a path; its edge leads to `final` | `value`: what the method returns there, if it returns a value (see [Data flow](#data-flow-of-calls)); `text`: how the language writes that value, such as `{:ok, …}`, also where the method computes it from values with a text (`arg1.color == "always"`, `div(arg1 + arg2, 2)`) |
  | `send` | send signal action: in Erlang and Elixir, a `send` of a message to a process | |
  | `receive` | accept event action: in Erlang and Elixir, a `receive` that waits for a message | |

  Every node but `initial`, `final` and `merge` has the source `line`
  where the file records one for it. A BEAM file records lines only for
  code that can fail, such as calls, so there tests, returns and most
  tail calls have no `line`.
- `edges`: the control flow, each from the node `from` to the node `to`,
  sorted by `from`, `to` and `guard`. The edges out of a decision have a
  `guard`: `true` and `false`, or `case 1, 2` and `default` after a switch
  or another test of one value against several, with the values written
  as the language writes them (`case :ok, :error` in Elixir;
  `case "one"`, `case RED` or `case Circle` in Java). The edges out of a
  `receive` have the guard `message` for the way when a message has come
  and, if it has a timeout, `after` and the time in milliseconds
  (`after 5000`, or `after …` where the code computes it); a message that
  no clause matches leads back to the `receive`.
  A `throw` has an edge to each `handler` (see `regions`) that may catch
  its exception, the innermost first, up to the one that surely does, and
  none if nothing in the method catches it; without these edges, an
  analyzer does not tell. A call that ends the program (`System.exit`) or
  never comes back leads to `final`. The nodes that nothing reaches behind a
  call that never returns stay, without edges, so that the n-th call of a
  method in the code is its n-th node; an output leaves them out, and
  calls made only there have no links.
- `regions`: the protected ranges of the code, as interruptible regions:
  the `nodes` in the range (sorted), the node `handler` where its exception
  handler starts, and the `exception` class it catches, or `any` for a
  `finally`.
- `cleanups`, if any: code that the source has once and the compiler
  copied to each way out of a protected range, such as a `finally` block
  or the `close()` of `try (…)` in Java. Each has its `copies`, at least
  two, in the order of the code: the nodes of each copy (sorted), one of
  them with a `handler` where the range throws. A viewer may draw one of
  them, with a way in and a way out for each.
- `truncated`: `true` if the graph was cut after its first nodes, because
  the method has more than its analyzer takes (Java 5,000, BEAM 500). Then
  edges and regions to the nodes left out are left out too, and there are
  no `cleanups`.
- `plain_parameters`: the parameters (from `0`, sorted) that the method
  makes calls on or hands to calls and whose type holds only plain values,
  if there are any (see [Plain values](#plain-values)).

`arguments` lists, for a call that is given a number constant, a string
constant or a class literal, what each parameter of the called method is
given, in order: the constant (`100`, `"open"`, `TimeoutException.class`,
a class by its simple name) or `null` for any other value. A call without
such constants has no `arguments`. A string constant is written as the
language writes it, cut after 200 characters with `…` at the end, and is
`"…"` where it is no valid UTF-8 or holds characters that are not
printable (other than line feed, tab and carriage return, which are
escaped).

##### Steps of a control flow

A technology often writes one step as several nodes: a for-each loop in
Java is four calls and a decision. The attribute `steps` of the function
says so, beside `control_flow`, which stays complete. The analyzer that
knows the technology marks the steps; viewers read them and need to know
no language or library. Each step has:

- `layer`: the technology whose step it is, such as `java`;
- `kind`: what the nodes do together (see below);
- `nodes`: their numbers, sorted.

| Kind | Means | Further fields |
|---|---|---|
| `iteration` | a loop over elements: its head and the nodes that only walk the elements, not its body | `head`: the decision with `for_each` |
| `creation` | an object is created, one attribute after the other: by a builder, by setters, by a constructor that stores its arguments or as a changed copy | `parts`, `type`, `result`, `copy` (see below) |
| `chain` | elements go through a chain of operators, one after the other, such as a stream | `elements`, `later`, `type`, `operators` (see below) |
| `mechanics` | nodes that the technology adds and the source does not say, such as the null check that `javac` puts before `owner::getName` | |
| `proceed` | the node where code that [intercepts](#cross-cutting-behaviour) goes on to what it intercepts, such as `proceed()` in `@Around` advice; or the call of a method, or of a lambda's body, that does so and says it with a step of its own | |

For example, `for (Pet pet : pets)` with `iterator()` at node 1, a merge,
`hasNext()`, the decision at node 4 and `next()`:

```json
"steps": [{"layer": "java", "kind": "iteration", "head": 4, "nodes": [1, 2, 3, 4, 5]}]
```

A `creation` says which attribute gets which value. `type` is the class
of the object and `result` the class of what the step results in: the
object, or its builder if no node of the step builds it; both are left
out where they are not known. `copy: true` says that the object starts as
a copy of another one. `parts` are in the order of the code, each one of:

| Part | Means |
|---|---|
| `{"node": n, "name": a}` | node `n` gives attribute `a` its value: the argument `argument` (from `0`) of `n`, computed by the nodes `calls`. Without `argument`, `n` calls a routine that sets the attributes `name` lists. `adds: true` if it only adds elements; `chosen_by` is a decision that only chooses the value |
| `{"call": n}` | the call `n`, whose result goes into several parts or which a decision tests |
| `{"decision": n, "branches": […]}` | a decision whose branches, each with `guard` and `parts`, hold only parts that set or call |
| `{"head": h, "node": n, "name": a, "body": […]}` | the loop with the head `h` adds an element to `a` with node `n` each time; `body` holds what comes before it: `{"call": c}`, and `{"decision": d, "on": g, "back": g}` for a decision that goes on in the body with the guard `on` and back to the head with `back` |

For example, `Order.builder().id(id).total(prices.sum(id)).build()`:

```json
"steps": [{
  "layer": "java", "kind": "creation", "nodes": [1, 2, 3, 4, 5],
  "type": "com.example.Order", "result": "com.example.Order",
  "parts": [
    {"node": 2, "name": "id", "argument": 0},
    {"node": 4, "name": "total", "argument": 0, "calls": [3]}
  ]
}]
```

A `chain` says what happens to the elements on their way. `elements` is
how many go in: `many`, `optional` (one or none) or `one`; `later: true`
says that they come after the function has returned. `type` is their type
as far as it is known. The flow goes straight through the nodes of a
chain. Those that belong to no operator make its elements, such as
`orders.stream()`. Each of the `operators`, in the order of the code, has:

- `node`: the call of the operator, and `nodes`: those that make its
  arguments, such as lambdas, sorted;
- `does`: what it does, in the same words for every technology (see
  below); left out where these have none for it;
- `limit`: the number it is given, of elements, or of calls at once;
- `error`: the only kind of error it handles, by its simple name;
- `fails: true`: its argument is an error, which goes on in the chain;
- `elements` and `type`: how many elements of which type go on after it;
  `elements` is `none` if the chain ends without a result. Without
  `elements`, `type` is that of the chain's result. In a type, `…` stands
  for a part that is not known;
- `receives`: whether the call it waits for gives `one` or `many`
  elements of `type`.

| `does` | The operator |
|---|---|
| `keep_if`, `remove_if` | keeps or removes the elements that meet a condition |
| `transform`, `expand` | makes one element, or many, of each |
| `sort`, `sort_by`, `drop_duplicates` | puts them in their own order or a given one, drops equal ones |
| `take_first`, `skip_first`, `take_any`, `take_smallest`, `take_largest` | goes on with some of them |
| `batch`, `group_by`, `combine`, `count`, `join_text` | puts elements together: into lists, by a key, into one value, their number, one text |
| `collect`, `collect_list`, `collect_set`, `collect_map` | gathers all of them |
| `check_any`, `check_all`, `check_none` | whether they meet a condition |
| `for_each`, `also_each`, `also_on_error`, `also_when_done` | does something with each element at the end of the chain, or on the side for each, on an error, or when the chain is done |
| `call_and_wait`, `call_and_wait_at_once`, `call_and_wait_in_order`, `call_and_wait_for_many` | starts another chain for an element and goes on with what it gives: for one element, for several at once, for one after the other, or with many elements for one |
| `if_none`, `if_none_instead` | goes on with a value, or another chain, if there are no elements |
| `on_error_return`, `on_error_instead`, `on_error_turn_into`, `retry`, `give_up_after` | goes on after an error with a value or another chain, turns it into another error, tries again, or fails after a time |
| `when_done`, `when_done_return` | waits for the end and goes on without elements, or with a value |
| `start`, `start_and_wait` | makes the elements flow, and waits for the result |

For example, `orders.stream().filter(Order::isOpen).limit(10).toList()`:

```json
"steps": [{
  "layer": "java", "kind": "chain", "nodes": [1, 2, 3, 4, 5],
  "elements": "many", "type": "com.example.Order",
  "operators": [
    {"node": 3, "nodes": [2], "does": "keep_if", "elements": "many", "type": "com.example.Order"},
    {"node": 4, "does": "take_first", "limit": 10, "elements": "many", "type": "com.example.Order"},
    {"node": 5, "does": "collect_list", "type": "java.util.List<com.example.Order>"}
  ]
}]
```

Several analyzers may mark steps of the same function, each for its own
technology. Two steps share no node, or one has all nodes of the other;
the outer one then stands for the inner one, which is what it is made of.
Steps are sorted by `nodes`; of steps with the same nodes, the one of the
higher layer comes later and stands for the others. A function without
such steps has no `steps`.

A viewer that finds no `text` writes a value or reference in a general
form, such as `getName()` or `ItemRepository::save`. The `beam` analyzer
writes `text` wherever it can say what the value is.

##### Plain values

A plain value is a number, a truth value, a character, a text or a
reference to a class: it holds no other object. An analyzer that knows the
types of the language marks where the code handles only plain values, with
`plain_result: true` on a call whose result another node uses, and with
`plain_parameters`. Viewers follow the object of a call back through the
data flow; a plain value cannot be where it comes from. For
`handlers.get(name)`, a plain `name` tells that the handler comes from
`handlers`.

##### Data flow of calls

`on` is the object a call of an instance method is made on, and `from`
lists, for a call or for the constructor of a `create`, what each
parameter is given, in order; `value` of a `return` is what the method
returns. They hold what the code proves, following
the values through local variables and joining them where paths meet,
so that viewers can tell which value goes into which object, such as the
fields of an object a builder fills. Each is a value:

| Value | Means |
|---|---|
| `{"node": n}` | the result of node `n` (a `call` or `create`) |
| `{"parameter": i}` | the method's parameter `i`, from `0` |
| `{"this": true}` | the object that runs the method |
| `{"constant": c}` | a constant: an `int` number, a string as the language writes it (`"open"`, written as in `arguments` above), or `null`; `…` for any other constant |
| `{"static": f}` | the static field `f` (class name, `#`, field name), such as an enum constant |
| `{"field": f, "of": v}` | the field `f` read from the value `v` |
| `{"computed": [v, …]}` | a value computed from these values, such as by arithmetic or string concatenation, or a list or array the code fills with them and hands on; a cast keeps the value as it is |
| `{"one_of": [v, …]}` | one of these values, by the path the code took |
| `{"tuple": [v, …]}` | a tuple the code builds of these values, in their order: a fixed group of values passed on as one value, such as a tuple in Erlang, Elixir or Python; a value of it that is not known is `null` |
| `null` | unknown: the code computes it in a way that is not followed |

A value that is not known is `null`, never guessed. A call of a static
method has no `on`; a call or constructor without parameters has no
`from`. On a node with `lambda: true`, the two tell what the code hands
on with the lambda, where it hands on something: `from` lists the values
that the body of a lambda captures (for Java, the first parameters of
the body, after the object that runs it), and `on` is the object that a
method reference is bound to (`owner::getName`), with `this: true` if it
is the object that runs the method (`this::log`). Values in `computed` and `one_of` are sorted, and both are cut
to `null` past a few values or levels.

`objects` of a call lists, as values of the calling method, the objects
that its result holds or is one of, where it comes from a collection or
another container of the standard library that only code in sight fills:
one that the method makes, or one in a private field. In
`for (Port port : List.of(new PortA(), new PortB()))`, the calls of
`List.of`, `List.iterator()` and `Iterator.next()` name the two nodes, and
so do those of a list from `new ArrayList<>()` with its `add`, of a map,
an `Optional`, an `AtomicReference`, a `BlockingQueue` or a `Future`, whose
tasks and callbacks return the objects. A `create` node of such a container
lists what it holds the same way. It is left out unless every object
in the container is known, and so once code outside the map gets the
container. An object that another method makes, or that the method gets from code
outside the map, but whose class is known, is a value with the key of
this class as `class`: in
`for (Port port : ServiceLoader.load(Port.class))`, of a class that
`META-INF/services` names.

`receives` of a node with `lambda: true` lists what the call that gets the
lambda or method reference gives it when it runs it, one value of the
calling method for each parameter past those in `from`: the parameter is
that value, or an object that it holds. In
`first.thenCombine(second, (a, b) -> b.run())`, `a` comes from `first` and
`b` from `second`. Of a container, the value is the node that makes it,
with its `objects`, or the objects themselves. A value is `null` where it
is something else, such as the key of a map. The `jar` analyzer sets it for the methods of the JDK
that it knows.

`objects` of an entry in the `fields` of a `unit` lists the keys of the
classes, sorted, of the objects that the field or the collection in it
holds, where the code in sight tells all of them and the type of the
field does not: `["app.PortA"]` for
`private final List<Port> ports = new ArrayList<>()` with
`ports.add(new PortA())`, and for `static final Port PORT = new PortA()`.

The `beam` analyzer gives them for Erlang and Elixir functions too,
following the values through the registers of the BEAM code. There a
value is an argument of the function as it came in (`parameter`, from
`0`), the result of a call or of the creation of an anonymous function
(`node`), a constant, a field of a map or struct with an atom key
(`field`, as `config.snapshot`), a tuple the code builds (`tuple`, as
`{:ok, value}`), a value the code builds or computes from others
(`computed`: a list, map or binary, such as a string interpolation, an
operator, or a part of a value, such as `elem(tuple, 0)`), or `one_of`.
A constant is written as the module's language writes it: an integer, a
float, an atom (`42`, `1.5`, `:ok`, `SdmapCore.Config`; `ok` in Erlang),
a string (`"open"`; `<<"open">>` in Erlang), a list of printable
characters (`~c"open"`; `"open"` in Erlang), or a literal of them in
tuples, lists, keyword lists and maps (`{:error, :enoent}`,
`[strict: [verbose: :boolean]]`, `%{"kind" => "decision"}`). A constant
is cut after 200 characters with `…` at the end; a binary that is no
printable text (see `arguments` above) and a constant too large to read
are `…`. Only a call on a module known only at run time
(`module.run(x)`) has `on`: the module. A tail call returns the result
of its call.

A call of a plain getter or setter stays a `call`; viewers can show it as
data flow through the called method's `property`. Arithmetic, local
variables, constants and static fields are no nodes, with one exception:
where a path between two nodes holds only such code, such as the body of
a loop that adds up numbers (`total += counts[i]`) or a branch that only
sets a variable, an `update` node stands for it, so that viewers draw
that path as a step rather than as an empty edge. Its `variables` list
the local variables the code changes, sorted, such as `["i", "total"]`.

`condition` is the condition under which the flow takes the edge with the
guard `true`, written as the source most likely states it, such as
`owner == null`, `isNew()`, `i < limit`, `i < counts.length` or
`value instanceof Owner`, and
after a switch the value switched on. It is named only where the values
compared come straight from calls (written `name()`, or `name(…)` with
arguments), fields, named local variables, the length of an array
(written `counts.length`), or number or string constants (written as in
`arguments` above). Where the
code computes the condition in another way, the decision has
`computed: true` instead, and its `line` shows where to look. A
condition is cut after 200 characters with `…` at the end.

`for_each` marks a decision as the head of a loop over the elements of a
collection, an iterator or an array (a for-each loop, or a loop written
by hand in the same way, such as `while (it.hasNext())`): the edge with
the guard `true` takes the next element, the one with `false` leaves the
loop. It has the loop variable's name (`variable`) and declared type
(`element`), and what the loop goes over (`over`: a variable, a field or
a call, written as in `condition`), each only where the code names it.
The calls that walk the elements (`iterator()`, `hasNext()`, `next()`)
stay in the flow; a step `iteration` names them (see
[Steps](#steps-of-a-control-flow)), so that viewers can hide them behind
the loop.

A BEAM file has no names of local variables. For Erlang and Elixir
functions, a condition is named where a value is compared with a constant
or another value, or tested for a type or a pattern, in the notation of
the module's language. It names the value where the code shows where the
value comes from: the function's argument as it came in, written `arg1`,
`arg2`, … (`Arg1` in Erlang); the message of a `receive`, `message`
(`Message`); the result of a call, written as the call without its
arguments (`MapServer.status(…)`, the last part of an Elixir alias;
`map_server:status(…)`); a part of such a value (`arg1.id`,
`elem(arg1, 0)`, `hd(arg1)`; `maps:get(id, Arg1)`, `element(1, Arg1)`);
or a built-in operation on such values (`arg2 * 60`, `length(arg1)`).
Constants are written as in the data flow above. A pattern is a tuple, a
list, a map with keys of any constants (`%{"kind" => _}`, read with
`arg1["kind"]`; `maps:get(<<"kind">>, Arg1)` in Erlang) or the bytes at
the start of a binary (`"--" <> _`, `<<_, "-", _::binary>>`,
`<<0, _::binary>>`; `<<"--", _/binary>> = Arg1` in Erlang). After a test
of one part of a binary against several values, the edges have the
patterns (`case "/" <> _, "~" <> _`).
Examples: `arg1 == :ok`, `arg1 == "always"`, `is_map(arg1)`,
`match?({:ok, _}, arg1)`, `MapServer.status(…).idle_s >= (arg2 * 60)`.
Where the value is another one, it is left out (`== :ok`, `{:ok, _}`).
Tests in a row keep the parts that have a text and write `…` for the
others (`match?({:ok, _}, arg1) and …`). Any other condition is
`computed`. A condition is cut after 200 characters with `…` at the end.

Static analysis gives every path through a method, not the path taken at
run time. It cannot tell which implementation a call through an interface
reaches, and it shows an exception only where the method throws it or a
region catches it. The `jar` analyzer reads `control_flow` from bytecode;
code that javac copies, such as a `finally` block, appears once per copy.
The `beam` analyzer reads it from the code of BEAM files; a path that ends
in a failure the compiler adds when no clause or pattern matches ends in
a `throw` with that `error`, so that the guard of a function's last
clause and a match such as `{:ok, v} = read(path)` stay visible. The way
the Elixir compiler adds for `x.field` where `x` is no map is left out.

### Attributes of Maven modules

Each module of a Maven project that builds an artifact is an `artifact`
of a source of its own, a [part](snapshots.md) of the project's source.
Its attribute `maven` says which module it is:

| Field | Meaning |
|---|---|
| `pom` | the path of the module's POM in the project |
| `packaging` | its packaging, such as `jar` or `war` |
| `built` | `false` if the snapshot has no built artifact of the module. The artifact then has its coordinates, but no `sha256`, `size` or `layout` and no code |
| `profiles` | the Maven profiles that the module's POM, its parents in the project and the POMs that list it as a module declare, by `id` and `declared_in` |
| `only_in_profiles` | the profiles that add the module to the project, if no profile applied does and it is not in the project without them |

Each profile has its `id`, the path of the POM it is `declared_in` (or
that POM's coordinates, `group:artifact:version`, if it is not in the
project), the members of the POM it `changes` (such as `dependencies` or
`modules`), and whether it was `applied`: it is active by default or was
asked for, so the map describes the project with it. Its `activation` is an object
with `default: true` if it is active by default, and the conditions
`jdk`, `os`, `property` (the name only) and `file` as text; without any,
the profile is active only when it is asked for. The conditions are never
evaluated, because they depend on the machine. The value of a property is
never part of the map. Maven profiles choose what is built; they are not
the profiles of an application's configuration, such as Spring's.

The module's artifact has a `depends_on` link to each dependency that its
POM declares or inherits: to the artifact of that module of the project,
or else to the `library`, which has `bundled: false` if the artifact does
not contain it. Test dependencies are left out. The link has the
dependency's `scope` (`compile`, `runtime`, `provided` or `system`),
`optional: true` if it is optional, and `profiles` with the ids of the
profiles that add it, if it holds only with one of them and none was
applied.

A `library` has such a link to each library that it needs in turn, with
the `scope` it has there, as Maven resolves it for the module: of several
versions only the one that Maven chooses. What another module of the
project needs is linked at that module's artifact, and also at its
`library` if the artifact contains it.

### Attributes of BEAM elements

An OTP release, as `mix release` or `rebar3 release` builds it, is an
`artifact` with the layout `otp-release`. Each application in its `lib/`
folder is a `library`; its modules are `unit`s in `namespace`s of that
library, and their functions are `function`s. An analyzer reads them
from the `.app` file of each application and from the chunks of the
`.beam` files. It parses them and never loads them into a running
system, and it creates no atoms from them.

A module is an Elixir module if its name begins with `Elixir.`, and
otherwise an Erlang module; its unit and functions have the layer
`elixir` or `erlang`, and a namespace and the artifact have the layers
of the modules they hold. Module names are written as in Elixir source: `SdmapCore.Build`
for the module `Elixir.SdmapCore.Build`, and an Erlang module by its
name, such as `sdmap_protobuf_wire`. An Erlang module whose name begins
with an upper case letter is written with a leading `:`, such as
`:Example`, so that it is told apart from an Elixir module.

| Type | Key | Attributes |
|---|---|---|
| `artifact` | `artifact` | `layout: "otp-release"`, `release` (its name) and `version` (from `releases/<version>/<name>.rel`), `erts_version` (from `releases/start_erl.data`); `sha256` and `size` if it is read from an archive |
| `library` | `path:` and the path of the application's folder in the release, such as `path:lib/sdmap_core-0.1.0` | `path`, `application`, `version`, `description` (from the `.app` file), `applications` (the applications it needs, from `applications` and `included_applications`, sorted), `otp: true` for an application that Erlang/OTP or Elixir ships, such as `kernel` or `logger`; layer `libraries` |
| `namespace` | the application, `/`, and the module name up to its last `.`, such as `sdmap_core/SdmapCore.Query`; `(default namespace)` after the `/` for a module name without `.` | none |
| `unit` | the module name, such as `SdmapCore.Build` | `kind` (see below), `behaviours` (the modules named by its `behaviour` attributes, sorted), `fields` (of a `struct` or `exception`, see below), `source_file` (the path of the source file that the `Line` chunk records, left out if it is absolute) |
| `function` | module name, `#`, function name, `/` and arity, such as `SdmapCore.Build#run/2` | `kind` (`function`, `macro`, `anonymous` or `callback`), `name`, `arity`, `access` (`["public"]` if the module exports it, else `["private"]`; `["private", "synthetic"]` for the body of an anonymous function, as for the body of a Java lambda), `line` (its first line, from the `Line` and `Code` chunks); for a callback `optional: true` if the behaviour declares it optional and `macro: true` for a macro callback |
| `component` | the module name, as for its unit | `framework: "beam"`, `stereotypes` and `behaviours` (see below); layer `otp`; its `parent` is the artifact, and it `represents` the module's unit |
| `resource_file` | the application, `/`, and the file's path in the application's folder, such as `sdmap_webmap/priv/app/index.html`, for each file in `priv/` of an application that Erlang/OTP or Elixir does not ship | `path` (the file's path in the release, such as `lib/sdmap_webmap-0.1.0/priv/app/index.html`), `size`, `sha256`, `media_type` (by its extension, as for Java resources); layer `resources`; its `parent` is the application's library |

The public API of each application is its contracts of the technology
[`beam`](technologies/beam.md): an `operation` under the artifact for
each exported function, macro and callback that the compiler did not
generate, which the function `exposes`.

A module whose BEAM file names a file of `priv/` of its own application
in its `external_resource` attribute (Elixir's `@external_resource`)
`reads_resource` that file with `compile_time: true`: it read the file
when it was compiled, such as to embed its content. The attribute holds
the path on the machine that compiled the module; only its part from a
folder `priv/` on is compared with the files of the application, and the
rest does not reach the map.

The `kind` of a unit follows from the functions that the module exports,
in this order: `protocol` if it exports `__protocol__/1`;
`implementation` if it exports `__impl__/1`; `behaviour` if it exports
`behaviour_info/1`; `exception` if it exports `__struct__/0` and
`exception/1`; `struct` if it exports `__struct__/0`; otherwise
`module`.

The `fields` of a `struct` or `exception` are those of its default
value, the literal map that `__struct__/0` returns, each with its `name`
and `access: ["public"]` (any code may read them), in the order of
`defstruct` as the literal list of `__info__(:struct)` records it (Elixir
1.14 and later), else sorted by name. Fields whose names begin with
`__`, such as `__exception__`, are left out. Fields have no `type`,
since a release keeps no typespecs, and their default values are never
recorded, since they may hold secrets. Erlang records leave no trace in
a release and have no fields.

A unit `references` every other unit of the map whose module its code
(the atom table) or its literals name, such as the module of a struct it
builds or matches, a module it calls, or a module in a list of modules,
as a Java class references every class it names.

A macro is exported as a function named `MACRO-` and its name, with one
more argument; its element has the name and arity as written in the
source. The body of an anonymous function (`fn … end` in Elixir, `fun
… end` in Erlang) is a function that the compiler names after the
function it is written in, such as `-run/2-fun-0-` for the first one in
`run/2`; its element has the `kind` `anonymous`, the key with that name,
such as `SdmapCore.Build#-run/2-fun-0-/2` (its arity counts the values
it captures too), and the name `fn 0 in run/2` (with the macro's name
and arity for one in a macro). Other functions that the compiler
generates, `module_info/0`, `module_info/1`, `__info__/1`,
`behaviour_info/1` and the other ones whose name begins with `-`, have
no element.

A module that implements the behaviour of an OTP process or application
(`gen_server`, `gen_statem`, `gen_event`, `supervisor` or `application`,
or in Elixir `GenServer`, `Supervisor`, `DynamicSupervisor` or
`Application`), or a behaviour of a unit of the map, is a part of the
application with a role, as a Spring bean is: a `component` represents
it. Its `behaviours` are those of the module's behaviours that make it a
component, sorted; its `stereotypes` name them, sorted and each once:
`gen_server`, `gen_statem`, `gen_event`, `supervisor` (also for
`DynamicSupervisor`) or `application`, and for a behaviour of the map the
last part of its name, written in lower case with `_` between words, such
as `analyzer` for `SdmapSdk.Analyzer`. Other behaviours, such as Elixir's
`Exception`, make no component.

A behaviour declares callbacks (`@callback` and `@macrocallback` in
Elixir, `-callback` in Erlang), which the compiler records only in the
code of `behaviour_info/1`. Each callback is a `function` of the
behaviour's unit with the `kind` `callback`, `access: ["public"]` and no
`line`, since it has no code; a macro callback has the name and arity as
written in the source. A behaviour that has a function of the same name
and arity as a callback, as a protocol has for each of its functions,
gets no element for that callback.

An exported function `implements` the callback of the same name, arity
and kind (function or macro) of each behaviour of its unit that the map
holds; where the behaviour has a function with code instead, the link is
[`overrides`](#overriding-and-implementing). A behaviour outside the map,
such as `gen_server` or Elixir's `Exception`, stays in the unit's
`behaviours` but has no elements, so it gets no link.

A function's `calls` links lead to the functions of the map that its
code calls by name, locally or in another module (such as
`SdmapCore.Build.plan(config)` or `:lists.reverse(list)`), each with
`order` by the first call in the code. Creating an anonymous function
counts as a call of it, as a Java method calls the body of a lambda that
it creates: `run/2` with `fn x -> plan(x) end` calls `fn 0 in run/2`,
which calls `plan/1`. An anonymous function implements no other
function, so it has no `implements` link. A generated function without
an element has no link either: the calls in its code count as calls of
each function that calls it, directly or through other such functions,
at the place where it does.

A call on a module known only at run time whose function the code names
(`module.run(x)`, `Module:run(X)`, `apply(module, :run, [x])`) is a call
of the callback of that name and arity: the only one of the behaviours in
the map, or else the one of the calling unit's own behaviour, as when a
behaviour's code calls its callbacks on the modules that implement it.
Its link has `dispatch: true`, as a call of an interface method in Java,
so that it leads on through the `implements` and `overrides` links, and
`heuristic: true`, since the analyzer pairs the call with the callback by
name. A call that matches several callbacks or none, a call whose
function is known only at run time too (`apply(module, fun, args)`),
calls of function values (`fun.(x)`), calls of modules outside the map,
such as those of Erlang/OTP and Elixir, and calls of macros (expanded
when the code is compiled) have no link.

An `application` that a `library` needs is also a `depends_on` link from
it to the `library` of that application, if the release holds it. Erlang/OTP
and Elixir's own applications are `library` elements without
namespaces, units and functions.

Files and environment variables that functions use through the standard
library are contracts of the release, as for Java: a file or folder that
a function reads or writes with Elixir's `File` or Erlang's `file` (or
lists with `Path.wildcard` or `filelib:wildcard`) is a `dataset` of the
technology [`file`](technologies/file.md), which it `reads` or `writes`
with `heuristic: true` and the `lines` of the calls. Its path is what the
code builds from strings with `<>`, interpolation, `Path.join`,
`Path.expand`, `filename:join` or `++`; an option with a default
(`Keyword.get/3`, `Map.get/3`, `maps:get/3`, `proplists:get_value/3`) is
its default, a part computed at run time is `{}`, and a path that the
function gets as an argument is looked up in its callers. An environment variable that a function reads by a constant
name (`System.get_env`, `System.fetch_env`, `System.fetch_env!`,
`os:getenv`) is a `config_source` of the technology
[`env`](technologies/env.md) whose namespace is the release's name; the
function `requires` it with `heuristic: true`, and `optional: true` if it
gives a default (see [Requirements on the
environment](#requirements-on-the-environment)).

The configuration keys of a release are `config_property` elements under
its artifact: the application and the path to the key, joined by `.`,
module names without `Elixir.`, such as `my_app.MyApp.Repo.username` for
`config :my_app, MyApp.Repo, username: …`; a value that is a keyword list
stands for one key per entry, one level deep. They are the keys that the
release's `releases/<version>/sys.config` sets, those that its
`runtime.exs` sets in the release's environment (the `env` that the
configuration of Elixir's `Config.Reader` names, such as `prod`), read
without running it, and those that a function reads with
`Application.get_env`, `Application.fetch_env`, `Application.fetch_env!`
or `application:get_env` with a constant application and key; such a
function `reads_config` the key and each key below it. `defined_in` names
the files that set a key. A key of `runtime.exs` `binds` the environment
variables that its value reads by a constant name and `requires` them,
and also those that a condition around it reads, with `heuristic: true`
and `optional: true` unless the value reads the variable with
`System.fetch_env!`; such a key lists the release's environment in
`required`. Values are never recorded.

The commands of a program that a public `main/1` of the release's own
applications starts are `operation`s of the technology
[`cli`](technologies/cli.md), namespaced by the release's name: the words
of the list of arguments that the code compares with constant texts, in
`main/1` and the functions of its application that get them. The
function that a command runs from `exposes` it with `heuristic: true`.
That is the last function shared by the call stacks of all places that
compare the command's last word, known from reading the command line,
with the same text again. The link's `calls` hold the calls of each
function on the command's paths from there. Where no place does, the
function that compares the last word when reading it exposes the
command. The options the code gives `OptionParser.parse/2` are
`config_source`s of the technology
[`argument`](technologies/argument.md) that the function `requires` with
`heuristic: true`.

[`examples/otp-release-map.json`](../examples/otp-release-map.json) is a
small map of an OTP release.

### Data types of JSON schemas

A [JSON schema](https://json-schema.org/) that an artifact ships, such as
a file in the `priv/` folder of an application of an OTP release, gives
`data_type`s with the layer `json_schema`, under the `library` or
`artifact` that holds the file. A file is a schema if it is a JSON object
whose `$schema` names a draft of json-schema.org. Its data types, in the
order of the file, are the schema itself and each definition of its
`$defs` (or `definitions`) that is an object with `properties` or an
`enum` with at least two values, and each such `enum` in a property of
these objects or in the `items` of one.

The key is `json_schema <base>` for the schema and
`json_schema <base>#<pointer>` for the others, where the base is the
schema's `$id` (without a trailing `#`), or else
`<application>/<path of the file>`, and the pointer is the JSON Pointer
to the type in the file, such as
`json_schema https://sdmap.io/spec/schemas/0.1/snapshot.schema.json#/$defs/source`.
The name is the schema's `title` (else the file name), the name of a
definition, or the name of the property of an enum.

The attribute `json_schema` holds:

| Member | Content |
|---|---|
| `file` | The path of the file in the application or artifact, such as `priv/schemas/config.schema.json` |
| `kind` | `object` or `enum` |
| `fields` | Of an object, its properties in the order of the file, each with `name`, `type`, `label` and, if its type is a data type of the map, `ref`: that data type's key without `json_schema ` |
| `values` | Of an enum, its values, each with `name`: a string as it is, any other value as JSON |

A field's `label` is `repeated` for an array of items, else `required`
if the object lists it in `required`, else `optional`. Its `type` is that
of the property, or of the items of an array: the name of the data type
or definition that a `$ref` names (a `$ref` to another file as written);
the JSON of a `const` or of an `enum` with one value; the data type of an
`enum`; the types of `oneOf` or `anyOf` joined by ` | `; the `type`, or
the types joined by ` | `; and `any` if the schema does not say.
Conditions (`if`, `allOf`), patterns and bounds are left out.

A schema does not say which files follow it. A `dataset` of the
technology [`file`](technologies/file.md) whose content follows a
schema `carries` its data type; which files these are comes from the
configuration (for an OTP release, the option `schemas` of the analyzer
`beam_io`).

### Attributes of Spring elements

The `spring` analyzer finds the outer surface of a Spring (Boot)
application. Paths of files inside an artifact are relative to its
classpath root (for example `BOOT-INF/classes/`); the attribute `path` and
the attributes naming files give the full path inside the artifact.

| Type | Key | Attributes |
|---|---|---|
| `operation` (technology `http`) | see [contract keys](#contract-elements) | `contract`; `http`: `method`, `path` (as written, such as `/owners/{id}`), `produces`, `consumes`, for a served endpoint `variables` (the path variables in the order of the `{}` of the address, each with `name` and `type`: `integer`, `number`, `boolean`, `uuid` or `text`), and for a requested endpoint `service` (as written in the code). The method `ANY` stands for a mapping without HTTP method |
| `config_property` | the configuration key, such as `spring.datasource.url`, or for an OTP release `my_app.MyApp.Repo.username` (see [Attributes of BEAM elements](#attributes-of-beam-elements)) | `defined_in` (files defining it, sorted), `profiles` (`default` for `application.properties` and `application.yml`), `required` (the profiles in which the key is [required from the environment](#requirements-on-the-environment), sorted; for an OTP release, its environment), `secret` (`true` for a secret key and for a key that a secret key's value delegates to). Values are never recorded (see [Configuration values](#configuration-values)). |
| `config_source` (technology `env`, `jvm_property`, `argument` or `file`) | see [contract keys](#contract-elements) | `contract`; `env`, `jvm_property`, `argument`: `name`; `file`: `path`, `config_tree` (`true` for a directory of files, one per key); `secret` (`true` if a secret key requires or binds it) |
| `dataset` (technology `sql`) | see [contract keys](#contract-elements) | `contract`; `sql`: `schema_files` (every schema file that creates the table, sorted), and from the first of them `schema_file`, `schema`, `columns` (each with `name` and `type`), `primary_key`, `references` (names of referenced tables) |
| `template` | the file's path below the classpath root, such as `templates/owners/details.html`; for a file of a web application outside the classpath, `/` and its path in the WAR, such as `/WEB-INF/views/owners.jsp` | `path`, `size`, `sha256`, `media_type`, `view_name`; it `represents` the `resource_file` of the same key |
| `trigger` (technology `schedule`) | see [contract keys](#contract-elements) | `contract`; `schedule`: `cron`, `zone`, `fixed_delay`, `fixed_rate`, `initial_delay`, `time_unit` |
| `trigger` (technology [`startup`](technologies/startup.md)) | see [contract keys](#contract-elements) | `contract`; one per application, handled by the methods of beans that Spring calls while the application starts |
| `component` | the class name of the bean | `framework` (`spring`), `stereotypes` (as on the class, see below); it `represents` its class, and the bean of a Spring Data repository also the classes with the code of its fragments (see below) |
| `channel` (technology `kafka`, `amqp` or `jms`) | see [contract keys](#contract-elements) | `contract`; `kafka`: `topic`; `amqp`: `queue`; `jms`: `destination` (as written in the code; a `${…}` placeholder stays as text) |
| `channel` (technology `spring_event`) | see [contract keys](#contract-elements) | `contract`; `spring_event`: `class` |

The `spring` analyzer also adds the layer `spring` and the attribute
`spring` to Java elements found by the `jar` analyzer: on classes
`{"stereotypes": [...]}` with values such as `application`, `configuration`,
`component`, `service`, `repository`, `controller`, `rest_controller`,
`controller_advice`, `configuration_properties` and `xml_bean` (declared in
a Spring XML file); on methods
`{"roles": [...]}` with `handler`, `listener`, `client`, `scheduled` and
`bean`, and on the handler methods of view controllers also `model` and
`views` (see [Model attributes and views](#model-attributes-and-views));
on the artifact,
if it bundles Spring libraries or has Spring classes,
`{"libraries": <number of bundled libraries of the Maven group
org.springframework or below>, "classes": <number of its classes with a
stereotype>}`. Attributes that
later analyzers add to elements of other analyzers are named after the
analyzer's type, so that analyzers for different frameworks cannot collide.

The code of a fragment of a Spring Data repository (an interface of the
application that the repository extends, such as `OwnerRepositoryCustom`)
is in the class that Spring Data finds by name: the name of the
fragment's interface, or that of the repository in the repository's
package, followed by `Impl` or by the postfix that
`@EnableJpaRepositories(repositoryImplementationPostfix = …)` sets. The
repository's bean represents that class too, unless the class is a bean
itself or several repositories use it.

#### Model attributes and views

A handler method of a controller whose methods return views (a
`@Controller` without `@ResponseBody`) has, in its attribute `spring`,
what it hands to its views, read from its bytecode and from that of the
helpers of its class that it calls. These are facts of the code, not of
a user interface; analyzers of user interfaces build on them.

`model` lists the attributes of the model, sorted by `name`, `source`,
`type` and `line`:

| Member | Meaning |
|---|---|
| `name` | The name of the attribute |
| `type`, `generic_type` | Its static type, if known (not `java.lang.Object`); `generic_type` with type arguments, where the code declares them, such as `java.util.Collection<org.example.PetType>` |
| `source` | `method`: a `@ModelAttribute` method of the controller or of a `@ControllerAdvice` that applies to it, which Spring calls before each of its handlers, named in `method` (its key): the attribute it returns, or one that a method returning nothing adds to its `Model`; `parameter`: a parameter of the handler bound as a model attribute, with `@ModelAttribute` or, for a type that is neither simple nor one Spring resolves otherwise, without it; `code`: a call in the code, such as `model.addAttribute(name, value)`, `put` on a model or a `Map` parameter, or `addObject` of a `ModelAndView` |
| `flash` | `true` for a flash attribute (`RedirectAttributes.addFlashAttribute`), which the model of the redirect's target receives |
| `line` | For `source: code`, the source line of the call in the method (for a call in a helper, the line of the call of the helper) |
| `heuristic` | `true` if the name is derived from the static type, as Spring derives it from the type at run time (`owner` for `Owner`, `petTypeList` for a `List<PetType>`); for `source: parameter`, where Spring takes the declared type, only if it is not certain that Spring binds the parameter: without `@ModelAttribute`, if the type is not in the map or the application has an argument resolver of its own |

`views` lists what the method returns as a view, one entry per path
through its code that returns one, sorted by `line`, `kind`, `target` and
`outcome`. A method that returns nothing (`void`) and does not write the
response itself (no parameter for the servlet response, an
`OutputStream` or a `Writer`) renders the view that Spring derives from
the request path: one entry per constant path of its mapping, without
leading and trailing slashes and the file extension (`/vets/summary.html`
gives `vets/summary`), with `outcome: ok` and no `line`. A path with a
variable names no view, since the name would be the value at run time:

| Member | Meaning |
|---|---|
| `kind` | `view` (a view name), `redirect` or `forward` (a `redirect:` or `forward:` URL, or a `RedirectView`) |
| `target` | The view name or URL as written, without the prefix; a part that the code computes is `{}`, such as `/owners/{}` for `"redirect:/owners/" + owner.getId()` |
| `outcome` | `ok`, `error` or `unspecified`: whether the path ends a success or an error, always with `heuristic: true`. It is told by the last of these on the path: a branch on `hasErrors()`, `hasFieldErrors()` or `hasGlobalErrors()` of Spring's `Errors` or `BindingResult` (the true branch is an error, the false one a success) and a call of their `reject` or `rejectValue` (an error). A path through an exception handler is an error. Any other path is a success if it is the method's only view or another path of the method is an error; otherwise the method branches on something that the analysis does not tell apart, and the path is `unspecified` |
| `condition` | For an `error`, what tells it: `hasErrors()` (or the other checks), `rejectValue(…)`, `reject(…)`, or `catch` and the exception's class |
| `line` | The source line of the return in the method |

A view name is a text of the code, as a template's `view_name` is; values
of attributes and other texts are never recorded.

### Attributes of Flyway elements

The `flyway` analyzer applies an artifact's Flyway migrations in their
order and records the database schema after the last one. `migrations`
lists the files that created and changed an element, by their full path
inside the artifact, in the order they were applied.

| Type | Key | Attributes |
|---|---|---|
| `dataset` (technology `sql`) | see [contract keys](#contract-elements) | `contract`; `sql`: `schema`, `columns` (each with `name` and `type`), `primary_key`, `references`; `flyway`: `migrations` |
| `db_routine` | the routine's name, qualified by its schema if one is named, in lower case | `sql`: `routine` (`function` or `procedure`), `schema`; `flyway`: `migrations`. It `exposes` its `operation` and `reads` and `writes` the tables its body uses, if they are known |
| `operation` (technology `sql`) | see [contract keys](#contract-elements) | `contract` (concept `call`); `sql`: `routine`, `schema` |

The `spring` analyzer runs after `flyway` and `jpa`: a table of a schema
file that they already found gets the attribute `spring` with its
`schema_files` instead of a second element. It links the methods of Spring
Data repositories and Spring JDBC with `reads`, `writes` (to tables) and
`requests` (to routines); a routine that no migration creates gets an
`operation` whose `sql.routine` is `function` or `procedure`, as the call
says.

### Attributes of HTML elements

The `html` analyzer reads the HTML documents and templates of an artifact
and records their [user interfaces](#user-interfaces). Its documents are
the `template` and `resource_file` elements with the media type
`text/html`, whichever analyzer found them, such as the files of a JAR's
classpath and the web files of a WAR, or the `priv/` files of an OTP
application; it reads each by its `path` through its source. Each
document is a `screen` whose key is the file's key, a child of the
element that holds the file (the artifact, or a library in it); it
`represents` the `template` of that key, or else the `resource_file`.

| Type | `ui.kind` | From |
|---|---|---|
| `screen` | `page` | the document; `label` from its `<title>` |
| `area` | `form`, `navigation`, `menu`, `toolbar`, `dialog` | `form`, `nav`, `menu`, `dialog`, and the ARIA roles `navigation`, `menu`, `menubar`, `toolbar`, `dialog` |
| `ui_element` | `link`, `button`, `field`, `select`, `checkbox`, `radio` | `a` and `area` with `href`; `button` and `input` of the types `submit`, `image`, `button`, `reset`; other `input`s except `hidden`, and `textarea`; `select`; checkboxes; radio buttons |
| `ui_element` | `element` | any other element with a handler of an event that a human causes (`onclick`, `ondblclick`, `onchange`, `oninput`, `onkeydown`, `onkeyup`, `onkeypress`, `oncontextmenu`, `onsubmit`), except `html`, `head` and `body`, and any other element that a dialect names |

The local name of an area or UI element uses, in this order, its `id`,
its `name`, a field binding of a dialect, the message key of its label
(`label_key`), or its constant label: an
`aria-label`, the text of a link or button, the `value` of an input
button (`alt` for an image), or the text of the field's `<label>`. The
values of fields are never recorded.

A link sends `GET` to its `href`; a form sends through each of its
submit buttons, whose `formaction` and `formmethod` win, or through
itself if it has none, with its `method` (`GET` unless `post`; a form
with `method="dialog"` sends nothing). A hidden input `_method` with
`PUT`, `PATCH` or `DELETE` in a `POST` form gives that method. A
request to a path of the application (`/…`) is the address of a `web`
interaction that the element `offers` and of the `http` operation it
`requests`, in each namespace of the `http` operations that the
artifact exposes (`null` if it exposes none); the operation is recorded
with the attribute `http` (`method`, `path` as written) only if no
other analyzer found it. A URL of another host is only requested, in
the namespace of that host. A form without `action`, and a relative
URL, depend on the address of the page, which the document does not
say: they get an `unresolved_address` diagnostic unless a dialect
resolves them. Fragments (`#…`) and other schemes, such as `mailto:`,
send nothing; `javascript:` URLs are embedded code.

Embedded code: `script` (a `<script>` of JavaScript), `external_script`
(`<script src>`), `handler` (an `on…` attribute, or `href` of a
`javascript:` URL), `style`, `style_attribute`, `external_style`
(`<link rel="stylesheet">`); scripts of other types, such as JSON data,
are not code. Each causes a `script_not_analyzed` or `style_not_analyzed`
diagnostic if the build has no analyzer of its language (`js`, `css`; see
[Embedded code](#embedded-code)), and a reference outside the artifact an
`external_resource` one. Problems of the parser are `malformed_markup` diagnostics, and its
limits `limit_exceeded` ones, with the parser's code (such as
`eof_in_tag` or `depth_limit_exceeded`) as `detail`.

### JavaScript in HTML

The `js` analyzer reads the JavaScript that an earlier analyzer marked as
`embedded_code` of the language `js`. In this version it reads the code
of event handlers (`handler`: an `on…` attribute or a `javascript:` URL)
as a list of statements, and reports a `script_not_analyzed` diagnostic
for scripts (`script`, `external_script`) and for each handler it cannot
read, with the attribute's name as `detail`. The code is parsed, never
run. In a handler it recognizes, after `return`, `void`, `!`, `&&`, `||`
and `?:`:

- a navigation to a constant path of the application, such as
  `location.href = '/owners/new'`, `location.assign('/owners')` or
  `window.open('/vets')`: the element offers the `web` interaction
  `GET` and that path, and requests the `http` operation, as a link to it
  would. Another URL is an `unresolved_address` diagnostic;
- a call of a function of the page, whose name is a dotted path of names
  that does not start at a browser object (`window`, `document`,
  `event`, `this`, `console`, `history`, `location` and the like): the
  element offers the `web` interaction `script` and that name (see
  [`web`](technologies/web.md)). Its body is not read. If the element, or
  one inside it, already offers an interaction that the markup sends
  (such as a link or a submit button), the handler goes with that one and
  offers nothing of its own, unless it cancels it (`return false`,
  `event.preventDefault()`): `onsubmit="return validate()"` checks a form
  before it is sent;
- calls of browser objects, such as `confirm(…)`, `alert(…)` or
  `event.preventDefault()`, and `return` with a constant: nothing.

Anything else in a handler is a `script_not_analyzed` diagnostic. The
`offers` link has the handler's event as `event` (`click` for `onclick`
and for a `javascript:` URL). Diagnostics are recorded at the nearest
screen or area of the element.

### UI flow

The `ui` analyzer runs after the analyzers that offer interactions (such
as `html`) and reads only the map. It builds the [flow](#flow) in the same
way for every technology:

- From an `interaction`, it follows the elements that `offers` it, their
  `requests` links to operations, and the code that `exposes` such an
  operation: one with the same contract id, or else one of the same
  technology and namespace that `matches` joins with it (see
  [Matching contracts](#matching-contracts)). From that code it follows
  the `renders` links to templates, and from them, backwards, the
  `represents` links to the screens and areas that show them. The
  interaction `leads_to` each of them, with `heuristic: true`.
- Where that code has views, as an analyzer of its framework records
  them (a member `views` of one of its attributes, such as
  [`spring.views`](#model-attributes-and-views)), they say more than
  `renders`, and the analyzer follows them instead: each view's `outcome`
  (`ok`, `error` or `unspecified`) is an outcome of the interaction, and it `leads_to`
  the screens and areas that show the templates whose `view_name` is the
  view's target. A redirect or a forward to a path leads where the code
  serving `GET` of that path, in the same namespace, leads when it
  succeeds, at most 3 redirects deep. An `error` whose `condition` checks
  the errors of a binding or rejects a value (`hasErrors()`,
  `rejectValue(…)`, `reject(…)`) has the feedback
  `{"kind": "validation", "side": "backend", "heuristic": true}`. All
  of it has `heuristic: true`.
- Whether a rendered template is shown after a success or, for example,
  again after a validation error, `renders` does not say, and it is not
  guessed: for code without views, the link's outcome is `unspecified`,
  an outcome that the analysis does not tell apart into `ok` and
  `error`.
- An interaction without `outcomes` gets the outcomes of its links (each
  with `heuristic: true`); one that has outcomes keeps them, and gets
  only the links of outcomes it has.
- An element that offers an interaction and requests an operation that
  no code of the map serves gets an `unserved_request` diagnostic, if
  code of the map serves other operations of the same technology and
  namespace (otherwise the code behind the interface is not in the map).
  It is recorded at the nearest screen or area of the element, with the
  element's location and the operation's address as `detail`.
- An address that could not be resolved (`unresolved_address`) stays
  open: the `ui` analyzer resolves nothing.

### Attributes of JPA elements

The `jpa` analyzer links each JPA entity to its table with `maps`. A table
that no earlier analyzer (such as `flyway`) found is created from the
entities that map it.

Tables are in the namespace of the application. For a module, an artifact
that applications of the map bundle as a library (same Maven group,
artifact and version), that is each application that bundles it: its
tables are elements of the application's source, below the application's
artifact.

| Type | Key | Attributes |
|---|---|---|
| `dataset` (technology `sql`) | see [contract keys](#contract-elements) | `contract`; `sql`: `schema`, `columns` (each with `name` and the Java `type` of its field), `primary_key`, `references`; `jpa`: `entities` (the class names, sorted) |

On an entity class it adds the layer `jpa` and the attribute `jpa` with
`entity` (the entity name), `table` (the table's address) and
`named_queries`: its named queries, each with `name` and either `query`
(JPQL, or SQL with `native: true`) or `procedure` (a stored procedure),
sorted by name. `associations` lists its associations that pass changes
on to the entity at the other end or load it with the entity, sorted by
`field` (its path, for one in an embedded object), each with `target` (the
class at the other end; none for an element collection), `cascade` (`ALL`,
`MERGE`, `PERSIST`, `REMOVE`, sorted), `orphan_removal: true` and
`fetch: EAGER`, where it has them.

Its `maps` links carry the attribute `fields`: each mapped field of the
entity and the column it is stored in (for a to-one relation, its join
column), as objects with `field` and `column`, sorted by `field`, then
`column`. A field of an embedded object (`@Embedded`, `@EmbeddedId`) is
named by its path (`price.amount`). A field the entity inherits, from an
entity or a `@MappedSuperclass` above it, has `declared_in`: the class
that declares it.

A `maps` link lists every field that objects of the class store in that
table, inherited ones included, so each class of a hierarchy has links of
its own:

| Inheritance | Links of a class |
|---|---|
| `SINGLE_TABLE` (the default) | one, to the table of the root entity |
| `JOINED` | one to the table of each entity of its lineage, each with the fields declared there (and the id) |
| `TABLE_PER_CLASS` | one, to its own table, with all fields; none for an abstract class |

A to-many field that owns its relation maps the class to more tables: to
a join table (`@ManyToMany`, `@OneToMany`), with the field and both of its
columns; to the target's table where the foreign key is (`@OneToMany`
with `@JoinColumn`); or to a collection table (`@ElementCollection`), with
the owner's id and the values (by path for an embeddable). Such a link
has the attribute `collection: true`; the class's own tables have none.
With Spring Data JDBC, every part of an aggregate that has a table of its
own, a single one included, has such a link from its owner, with the
columns that refer to the owner.

In a hierarchy with a discriminator column (`SINGLE_TABLE`, or `JOINED`
with `@DiscriminatorColumn`), the link has the attribute `discriminator`:
the `column` and the `value` that marks the class's rows.

### Attributes of graph data

A graph database stores nodes, which have labels, and relationships of a
type between them. The nodes with one label and the relationships of one
type are each a `dataset`, so that readers can tell who creates a
relationship as well as who writes the nodes at its ends. A node with
several labels belongs to the `dataset` of each.

Whatever the technology (such as [`neo4j`](technologies/neo4j.md)), such a
`dataset` has the attribute `graph`:

| Member | Meaning |
|---|---|
| `kind` | `node` or `relationship` |
| `properties` | The properties that the code names, sorted by `name`, each once: `name`, and `type` (as the code declares it) if known |
| `identifier` | The names of the properties that identify a node or relationship, sorted |
| `ends` | Only for a relationship: the labels it leads `from` and `to`, sorted by `from`, then `to`; an unknown one is left out |

Graph databases need no schema: the attribute says what the classes and
queries of the artifact name, not all that the database may hold.

A class that an object-graph mapper stores in the graph `maps` to its
nodes or relationships. In `fields`, `column` is the name of the property.
A field that holds relationships `maps` the class to them with
`collection: true`, and its `column` is their type.

### Attributes of components

| Type | Key | Attributes |
|---|---|---|
| `component` | defined by the analyzer that finds it; for a component made of one class, the class name | `framework` (the analyzer's type, such as `spring`), `stereotypes` (sorted, such as `["service"]`) |

The type is not tied to one framework: analyzers for other frameworks
(for example CDI or Micronaut) use it as well, with their own
`framework` and stereotypes.

#### Setup

The code that builds what the application runs on (servers, channels,
clients, data sources, interceptors) is gathered in one place per
artifact, so that a viewer can show it apart from the code that uses it:

| Component | Key | Attributes |
|---|---|---|
| The setup of the artifact | `setup` | `framework: "sdmap"`; layer `setup`; its `parent` is the artifact |
| The setup of one technology | `setup <technology>`, such as `setup grpc` | `framework: "sdmap"`, `setup`: `technology`; layer `setup`; its `parent` is the setup of the artifact |
| A thing that the setup builds | defined by the analyzer that finds it | `framework` (the analyzer's type), `setup`: `kind` (such as `server`, `channel`, `stub`, `interceptor`; the technology defines the kinds) and what configures it, as the technology defines; layer `setup`; its `parent` is the setup of its technology. It `represents` the methods that build it, or, for a class that only builds it (such as an interceptor), that class |

Any analyzer that finds such a thing creates the setup components it needs
if the map does not have them yet; their keys are fixed, so every analyzer
arrives at the same ids. A thing of the setup represents **methods**, not
their class, when the class also does other work (such as a Spring
`@Configuration` class with several `@Bean` methods): the methods' own
representer shadows them, and the class's representer keeps the rest (see
[Representation and views](#representation-and-views), rule 2).

#### Aspects

Code that the framework runs around other code, without a call there (see
[Cross-cutting behaviour](#cross-cutting-behaviour)), is an **interceptor**:
a `component` with the layer `aspects` and the attribute `aspect`:

| Member | Meaning |
|---|---|
| `concerns` | What it is for, sorted, from the list of [concerns](#concerns); only where the mechanism says so (such as `@Transactional`), never guessed from a name |
| `mechanism` | How it is attached, as for the `intercepts` link, if the same for all its links |

An interceptor with code of its own (a Spring `@Aspect` bean, a servlet
filter, an interceptor class) is the component that represents that code,
such as its bean. An analyzer that finds a class with no component yet
creates one that represents the class. An interceptor that the framework
provides, with no code in the map (such as Spring's transactions behind
`@Transactional`), is a component of its own:

| Component | Key | Attributes |
|---|---|---|
| The aspects of the artifact | `aspects` | `framework: "sdmap"`; layer `aspects`; its `parent` is the artifact |
| An interceptor that a framework provides | `aspect <framework> <concern>`, such as `aspect spring transaction` | `framework` (the analyzer's type), `aspect`; layer `aspects`; its `parent` is the aspects of the artifact; it represents nothing |

As for the setup, their keys are fixed, so every analyzer arrives at the
same ids. The interceptors of gRPC are part of its [setup](#setup).

### Layers

Layers group elements and links by technical concern, so that a viewer can
show or hide them. Layer names match `^[a-z][a-z0-9_-]{0,63}$`. Version 0.1.0
uses: `java`, `spring`, `config`, `database`, `templates`, `jobs`,
`resources`, `libraries`, `messaging`, `clients`, `jpa`, `grpc`, `json_schema`, `setup`, `aspects`, `ui`, `elixir`, `erlang` and `otp`. Other names MAY be used by plugins.

### Bundled elements

Elements bundled from a referenced map carry the attribute `origin`, see
[References between maps](map-references.md#reference-or-bundle).

### Attribute values

Attribute values are JSON values without fractions: strings, integers
between -(2^53 - 1) and 2^53 - 1, booleans, `null`, arrays and objects of
these.

## Links

| Member | Meaning |
|---|---|
| `type` | One of the link types below |
| `from`, `to` | Element ids |
| `attributes` | Further facts, as for elements |

| Type | From → to |
|---|---|
| `calls` | function → function |
| `references` | unit → unit it uses |
| `injects` | unit → unit injected into it by a framework |
| `reads_config` | unit or function → `config_property` |
| `reads_resource` | function → `resource_file` of its artifact that it reads from the classpath, such as through `getResourceAsStream` or a `classpath:` location; unit → `resource_file` that its code was compiled from, such as a file that an Elixir module names with `@external_resource`, with `compile_time: true` (structural, not a realization: the file is part of the artifact, not an interface to another system) |
| `renders` | function → `template` |
| `exposes` | function or `db_routine` → `operation` it serves (realization, role `in`) |
| `requests` | function → `operation` it calls (realization, role `out`); also a `ui_element` or `screen` → the `operation` that the browser or toolkit calls for it, such as the HTTP request of a form or a link |
| `listens` | function → `channel` it receives messages from (realization, role `in`) |
| `publishes` | function → `channel` it sends messages to (realization, role `out`) |
| `reads` | function or `db_routine` → `dataset` it reads (realization, role `in`); attribute `via` for a table that a query reaches through joins of associations: each root entity of the query (`entity`, its class name) with the path of fields from it (`path`, such as `availabilities.prices`), sorted by `entity`, then `path`; a table without `via` is one the query names itself; attribute `named` (`true`, only together with `via`) for a table that the query both names itself and reaches through joins |
| `writes` | function or `db_routine` → `dataset` it writes (realization, role `out`); attribute `via`, as for `reads`, for data that saving or deleting an entity also writes through its associations, such as the related nodes and relationships of a graph |

A `reads` or `writes` link may have the attribute `lifecycle` where the
access surely goes through the life of objects of an entity, so that the
persistence framework runs their callbacks (see [Cross-cutting
behaviour](#cross-cutting-behaviour)): each concrete entity (`entity`,
its class name) with the `events` that the access sets off (`persist`,
`update`, `remove`, `load`, sorted), sorted by `entity`, each once. For
JPA, saving an entity through a repository or `EntityManager.persist`
has it, a bulk update, native SQL or JDBC does not. An access that JPA
cascades to the entities its associations reach (`cascade`,
`orphanRemoval`) also writes their tables, each with a `lifecycle` of
the events cascaded to them. It also writes the join and collection
tables of the entities it changes, without a `lifecycle`. An access that
loads an entity also `reads` the tables of what JPA loads with it (`fetch`
`EAGER`), with `via` and, for an entity, a `lifecycle`. Readers run the
callbacks of an access only from its `lifecycle`; an access without it
sets off none.

A `requests` or `publishes` link may have the attribute `clients`: the
ids of the `component`s of the [setup](#setup) that the call goes
through, such as a gRPC channel, an HTTP client bean or a message
template (sorted, each once). More than one means the analyzer cannot
tell which of them the call uses; such a link is `heuristic`. Code that
[intercepts](#cross-cutting-behaviour) such a client runs where a chain
leaves code along the link (rule 7 of [Following a
chain](#following-a-chain)).

A `reads` or `writes` link from code that runs as a callback (rule 8 of
[Following a chain](#following-a-chain)) may have the attribute
`entities`: the class names of the entities (sorted, each once) for
whose objects alone it accesses the data, such as Hibernate Envers
writing the audit table of an entity's table. Such an access happens
only where that code runs as a callback for one of them; readers that
follow the code otherwise leave it out.
| `handles` | function → `trigger` that starts it (realization, role `in`) |
| `requires` | function, unit or `config_property` → `config_source` it needs a value from (realization, role `out`) |
| `provides` | element of a runtime environment → `config_source` it gives a value through (realization, role `in`) |
| `offers` | `screen`, `area`, `ui_element` or `function` → `interaction` that it lets a human start (realization, role `in`; see [User interfaces](#user-interfaces)) |
| `uses` | element that stands in for a human, such as the method of a UI test or a script → `interaction` it starts (realization, role `out`) |
| `includes` | `screen` or `area` → shared `area` that it shows, such as the navigation bar of a layout (structural); attribute `conditional: true` if it is shown only under a condition; never in a circle |
| `leads_to` | `interaction` → `screen` or `area` that a human is on after it ends with one of the `outcomes` (structural); see [Flow](#flow) |
| `binds` | `config_property` → `config_source` that the framework can bind the key from |
| `depends_on` | `artifact` or `library` → `artifact` or `library` that it needs, such as an OTP application → an application named in its `applications`, or a Maven module → [its dependencies](#attributes-of-maven-modules) (structural, not a realization) |
| `overrides` | function → function with code that it overrides (see [Overriding and implementing](#overriding-and-implementing)) |
| `implements` | function → function without code that it implements, such as an abstract or interface method, also as the body of a lambda (`lambda: true`; see [Overriding and implementing](#overriding-and-implementing)) |
| `maps` | `unit` → `dataset` it is mapped to by an object-relational mapper, such as a JPA entity to its table (structural, not a realization); attribute `fields` (see [Attributes of JPA elements](#attributes-of-jpa-elements)) |
| `copies` | `unit` → `unit` that code copies field values into (see [Copies between classes](#copies-between-classes)) |
| `derives` | `unit` → `unit` it is derived from, such as a Spring Data projection → its entity (UML: abstraction «derive»); attribute `fields`: each derived property (`field`) and the path of fields it comes from (`path`, such as `customer.name`); a property computed from fields rather than copied has an entry for each path it reads, each with the `expression` as written in the source (such as `concat(o.number, c.name)` or `#{target.firstName + ' ' + target.lastName}`), read but never evaluated; sorted by `field`, `path`, then `expression`; `heuristic: true` where paired by name |
| `represents` | element of a higher layer → element it stands for, such as a `component` → its class (see [Representation and views](#representation-and-views)) |
| `carries` | `operation` → `data_type` that it takes or gives, with the attribute `role` (`request` or `response`); `interaction` → `unit` or `data_type` that it takes or gives, with the attributes `input` and `output` instead of `role` (see [Information](#information)); `dataset` → `data_type` whose schema its content follows, without attributes (see [Data types of JSON schemas](#data-types-of-json-schemas)); structural, not a realization |
| `presents` | `screen`, `area` or `ui_element` → `unit` or `data_type` whose fields it shows or edits, with the attributes `shows`, `edits` and `errors` (see [Information](#information)); structural, not a realization |
| `matches` | contract → contract whose address pattern meets its own (see [Matching contracts](#matching-contracts)); structural, not a realization; always `heuristic: true`, with the attribute `basis` (`pattern`, `suffix` or `namespace`) |
| `intercepts` | the code that runs (a `function`, or else the interceptor's `component`) → the place where it runs: a `function`; an `artifact`, `library`, `namespace`, `unit` or `component` for all the functions within it that the mechanism reaches; a contract other than a `config_source` (with `side`); or a `component` of the setup, such as a client or a gRPC service; see [Cross-cutting behaviour](#cross-cutting-behaviour) |

There is at most one link of a type between two elements.

A link found by a heuristic rather than read from the input carries the
attribute `heuristic: true`. The `spring` analyzer's `renders` links are
such links: a controller method renders a template if the template's view
name appears as a string constant in the method. So are its `exposes`
links of functional routes, read from the bytecode of the methods that
declare them.

A `requests`, `publishes`, `reads`, `writes` or `reads_resource` link
may carry the attribute `lines`: the source lines of the calls in the
method's code that make the request, send the message or access the
file, sorted, without repeats, each from 1 to 65535. With the
method's [`control_flow`](#control-flow), they place the use among the
method's steps, so that a reader can tell under which conditions it
happens. The `spring` analyzer sets it for the requests and messages it
finds at calls in the bytecode (`RestTemplate`, `RestClient`, `WebClient`,
`KafkaTemplate`, `ApplicationEventPublisher`), the `grpc_java`,
`grpc_spring` and `spring` analyzers for the gRPC requests at calls of
stub methods, the `java_io`, `beam_io` and
`spring` analyzers for the files and resources code reads and writes,
and the `spring` analyzer for the tables, graph data and routines that
code reads, writes and calls through a template, a client, an entity
manager or a session (`JdbcTemplate`, `JdbcClient`, `SimpleJdbcCall`,
`EntityManager`, `JdbcAggregateTemplate`, `Neo4jTemplate`, …) or through
a repository method that the repository does not declare itself,
from the `call` node of the control flow; a use that is
not made at a call of the method (a repository method with its query, an
HTTP interface method, a reply by `@SendTo`) or whose method has no
control flow has none.

A `listens` link may carry attributes that say when the listener runs:

- `synchronous: true`: the listener runs in the thread of the sender,
  before sending returns, such as a Spring `@EventListener` without
  `@Async`. Without it, the message is delivered later, as with a message
  broker.
- `phase`: the step of the sender's transaction after which the listener
  runs, as the framework names it in lower case, such as `after_commit`
  (`@TransactionalEventListener`).
- `condition`: the condition under which the listener runs, as written in
  the code (such as a SpEL expression); it is not evaluated.

An `exposes`, `listens` or `handles` link may carry the attribute
`calls`: an object that maps the id of a method to the ids of the methods
it calls for this entry, sorted (the list may be empty). It is for
methods that serve several entries, each in a branch of their own, such
as an Elixir function with a clause for each command of a command line,
or one that gets the parsed command and passes it on. For a method it
lists, a viewer follows only the listed calls for the entry, and an
entry of another branch does not reach the listed methods through it; a
method it does not list serves the entry with all its calls. Without the
attribute, all calls of all methods serve the entry. For a call with
`dispatch: true`, the list names the methods that it reaches for the
entry instead of the called one (which it names too if that has no code);
a list that names none of them with code leaves open which one runs.

The build derives `calls` for an entry where the code behind it shows the
objects that a method works on: those that the callers hand to it, that
they store in a field of an object that they make for the entry, or that
the `beans` below name. In `send(new PdfPort())` behind one endpoint and
`send(new CsvPort())` behind another, `send` lists the `run` of its own
class for each; a call of a library on a lambda that a caller hands over
(`task.run()`) leads to that lambda alone. A method that gets something
unknown for the entry is not listed. A contract whose address is the
method itself, for callers in other artifacts, is no such entry: any
object may arrive there.

An `exposes`, `listens` or `handles` link may carry the attribute
`beans`: the keys of the classes of the objects that the framework calls
the method on, sorted, where the analyzer can tell and they are not just
the class of the method. A listener method of an abstract class runs on
the bean of each component below that class that inherits it. The method
is called once for each of them (see [Narrowing a dispatched
call](#narrowing-a-dispatched-call)). Where a dispatched call in the code
that runs on these objects reaches fewer methods there than elsewhere,
`calls` says so: `GET /orders/list` and
`GET /invoices/list`, both served by a method of a common super class, go
on to the method of their own class each.

An `injects` link may carry the attribute `points`: the places where the
unit holds what it gets injected of the other unit, sorted, each an object
with

- `field`: the name of the field that is injected, or that a constructor
  or setter stores the injected parameter in, or `method`: the key of a
  method whose result the framework provides (such as a Spring `@Lookup`
  method);
- `beans`: the keys of the classes of the objects that arrive there,
  sorted, as far as the analyzer can tell from the code: of the unit the
  link leads to, of the units below it, or of a function where the
  object is a lambda or method reference. It is left out where the
  analyzer cannot tell; then any object of the type may arrive.

A viewer that follows a call made on such a field or method reaches the
methods of these classes only. A field of a super class is listed on the
links of the classes below it that the framework creates.

A `calls` link may carry the attribute `order`, an integer: the rank of the
call among the `calls` links from the same method, by the first place in
the method's code where the called method is called. The ranks of one
method's `calls` links are `0`, `1`, `2`, … without gaps or repeats. A
method that calls another one several times has one link, ranked by the
first call. Analyzers that know the order of calls set it on every `calls`
link of a method, or on none; viewers use it to draw calls in sequence (for
example in sequence diagrams). The `jar` analyzer reads it from the
bytecode, in which branches and loops are not resolved: the order is the
order of the code, not necessarily the order of execution.

A `calls` link leads to the method that the call **resolves** to: the
method the code names, or, if its class does not declare it, the one it
inherits, as the runtime resolves it. For Java this is the JVM's method
resolution: the class, then its super classes, nearest first, then the
most specific default method of its super interfaces (or, if none has
code, an abstract one, the first by class name). Analyzers resolve only
among the classes they know; a call that resolves to a method outside the
map has no link, unless it is virtual and names a class of the map that
inherits the method from outside: then it leads to an inherited method of
that class (see [Overriding and implementing](#overriding-and-implementing)).

A `calls` link may carry the attribute `dispatch: true`: the call is
virtual and the method it resolves to can be overridden, so at run time it
may reach a method that overrides or implements it instead (see
[Overriding and implementing](#overriding-and-implementing); for Java: an
`invokevirtual` or `invokeinterface` call, or a method reference of that
kind, of a method that is neither a constructor, `private`, `static` nor
`final`, in a class that is not `final`; for Erlang and Elixir: a call
on a module known only at run time, see [Attributes of BEAM
elements](#attributes-of-beam-elements)). Without the attribute, the call
reaches exactly the linked method. Where a call is made several times in a
method, `dispatch` is set if any of them is virtual.

#### Lambdas

The code writes a lambda, method reference or anonymous function where it
makes it, not where it runs. The method has a `calls` link to its code. A
`call` made on it in the same method (`Runnable r = () -> a(); b();
r.run();`) names its code as `method`, or as `handed` if it is one of
several. If nothing in the method is known to run it, because the method
only stores it or gives it to code that does no more, its node has
`kept: true` and the link `handed: true`, which makes what lies behind it
possible. If the code shows that nothing can run it, as where it goes to a
method that does not use it or into a field that no code reads, its node
has `kept: true` too, but there is no link. In doubt, an analyzer sets
neither.

The `jar` analyzer knows objects of the JDK that run what they get only
later. The code of a `Thread` that the method never starts, of a
`FutureTask` that it never runs, in a queue that it never reads, or behind a
`CompletableFuture` that nothing completes has no link. Code that runs only
after a failure (`exceptionally(…)`, a `RejectedExecutionHandler`) is
possible.

Some code runs a lambda later than the call that gets it: `map` of a
stream runs nothing before a call such as `toList` reads the stream. If the
method makes other calls in between, the lambda's node names the node that
runs it as `runs`. The `jar` analyzer sets both.

#### Code that runs in parallel

A method can start code that runs beside it and go on at once
(`pool.execute(() -> audit(id)); save(id);`). Two attributes of a `call`
or `create` node say so:

- `parallel: true`: the code that runs at this node, that is a lambda placed
  there (see [The order within a method](#the-order-within-a-method)) or a
  method it lists as `handed`, runs in parallel to the steps behind the
  node.
- `waits_for`: the numbers of the nodes whose code is done before the flow
  goes on behind this node, sorted (`f.get()` on what `pool.submit(…)` at
  one of them gave). A node that starts several tasks and waits for them
  itself (`pool.invokeAll(tasks)`, `names.parallelStream().forEach(…)`)
  names itself. On a node with `parallel: true` that does not name itself,
  the method goes on at once, and only the code of the node waits
  (`f.thenAccept(…)`). It may also name a call whose method starts code
  and leaves the waiting to its caller, or a call that a framework runs
  asynchronously.

`waits_for` names only what the node itself waits for, not what that waited
for before. A node that waits again for several that an earlier node has
already waited for need not name them again. What no node waits for may run
until after the method has ended. A reader must not say that a step comes
after code in parallel before the flow has passed a node that waits for it.

The `jar` analyzer sets both for the JDK: executors, `Thread`, `Timer`,
`CompletableFuture`, fork/join tasks, parallel streams and `CountDownLatch`.
It follows futures through variables, collections and streams of one method.
An executor counts as one that uses other threads unless the code shows that
it runs its tasks in the calling thread (`Runnable::run`) or its class
is named so (`SyncTaskExecutor`).

#### Calls by reflection

Where the code of an artifact names what a call by reflection runs, the
`jar` analyzer treats it as a call of that code: the node names the method
and the link is a plain `calls` link. The class is a constant
(`Order.class`), a constant name (`Class.forName("a.Order")`), the class
of an object that the method creates, or what all callers in the map pass
for a parameter.

- `type.getMethod("save").invoke(order)`, and a `MethodHandle` found by
  name: a call of the method. Of several with the name, and of the
  methods with an annotation that a loop over the methods of a class asks
  for, each link has `handed: true`.
- `type.getDeclaredConstructor().newInstance()`: a `create` node.
- A call on what `Proxy.newProxyInstance` gives: a call of `invoke` of its
  handler, and not of the classes that implement the interface.
- `server.registerMBean(bean, name)`: links with `handed: true` to the
  operations that the management interface of the bean declares.

Any other call by reflection keeps `indirect: true` and has no link.

#### Calls that Java makes by itself

Java runs some methods that no call in the code names. The `jar` analyzer
adds a link with `handed: true` to each, and the node where it happens
lists them as `handed`:

- `"" + order`, `String.format("%s", order)`, `out.println(order)`:
  `toString`. The node is the one that uses the text.
- `orders.contains(order)`, `prices.get(order)`: `equals` and `hashCode`.
- `Collections.sort(orders)`, `new TreeSet<Order>().add(order)`:
  `compareTo`.
- `out.writeObject(order)`, `(Order) in.readObject()`: `writeObject`,
  `readObject`, `writeExternal`, `readExternal`, `writeReplace` and
  `readResolve`.
- `e.getMessage()` in a `catch`: the method of each exception of the map
  that may arrive there.
- The first use of a class (`new`, a static method, a static field): its
  static initializer and those of its super classes. It runs once, so
  each method that uses the class may be the one that causes it.

The class is the one the code creates or declares; a link has
`dispatch: true` where a class below it may override the method. Only a
method that leads to a call with an effect has such a link: one outside
the map that does more than work on values in memory or write a log. A
`toString` that only joins texts has none.

#### Objects handed to code outside the map

Code outside the map calls back: `executor.execute(new Task())` runs
`Task.run()`, though the method that hands the task over names no `run`.
A `calls` link may carry the attribute `handed: true`: the method does
not call the linked method itself, but hands an object that has it to
code outside the map, which may call it. The `call` or `create` node
that hands the object over lists the methods as `handed`, and the link
is ranked by the place of that node. The `jar` analyzer sets it where the control
flow of one method shows it:

- a call or constructor whose code is not in the map gets an object of a
  class of the map (one that the method creates, or `this`) as an
  argument whose parameter has a type outside the map other than
  `java.lang.Object`; or
- a call whose code is not in the map is made on an object that the
  method creates, unless the call reads or sets a property by its name
  (`getName()`, `isOpen()`, `setName(value)`); or
- a call whose code is not in the map is made on an object in a field that
  holds code of the map: it got it from its constructor, from a call that
  made it or from one that registers it (`new Thread(this::work)`,
  `ThreadLocal.withInitial(λ)`, `changes.addPropertyChangeListener(λ)`),
  or its class overrides it as a `protected` method or as `run`. Calls
  that by their name only read, register or remove something
  (`isAlive()`, `removeListener(…)`) have no such link; or
- a call whose code is not in the map gets the code that a field keeps, or
  a collection whose elements are there to be run
  (`names.sort(ORDER)`, `pool.invokeAll(List.of(new Job()))`).

The methods are the ones that code outside the map can know: the public
and protected instance methods with code, declared in the class or in a
super class in the map, that override or implement a method of a type
outside the map, or may do so because a type above the class is not in
the map. Constructors, plain getters and setters (see `property`) and
methods that `java.lang.Object` declares are left out; a bridge method
stands back for the method of its name. Whether the code outside calls
any of them is not known, but of some common types of the platform the
analyzer knows what they declare (`Runnable`, `Callable`, `Comparator`),
and leaves out the other methods of the class. A reader that tells what
may happen from what does happen counts what lies behind such a link as
possible. A link to a method that the method also calls itself has no
`handed`.

Of common methods of the JDK the analyzer knows what they run, and
leaves out the rest: `execute` of an own `ThreadPoolExecutor` runs its
`beforeExecute` and `afterExecute`, but not its `terminated`. Where such a
call runs the code in any case and gets one known object
(`pool.submit(new Job())`, `new Mailer().start()`,
`pool.invokeAll(List.of(new Job()))`), the link has no `handed`; the node
still lists the method there.

Where the object is created and the call that names a method of a type
outside the map is made on it in the same method
(`Supplier<String> names = new Loader(); names.get()`), the call is a
plain call of the method of the class: the link and the node lead
there, without `handed`.

A call that names a method of a type outside the map and is made on a
field, on what calls on the field give (`handlers.get(key)`), or on what
a method of the source returns, reaches the lambdas, method references
and objects that the code of the source keeps there, where they implement
the method and lead to a method of the source:
`handlers.get(key).accept(event)` calls what
`handlers.put(key, this::first)` or `handlers.put(key, new Audit())`
puts there. One is a plain call like the one above. Of several, the code
does not tell which one runs: each gets a link with `handed: true`, and
the node lists them as `handed`. The elements of a field that a call
hands to a lambda (`tasks.forEach(t -> t.run())`), and an object that a
method creates and passes to a method of the source that calls it
through a type outside the map, get such links too.

### Overriding and implementing

An `implements` or `overrides` link says that a method stands in for
another one: at run time, a call of the `to` method marked
`dispatch: true` may reach the `from` method instead. The link is
`implements` if the `to` method has no code (an abstract method, or an
interface method without a default), and `overrides` if it has code (a
concrete method, or a default method). Both lead only to the **nearest**
methods: the first declaration in the chain of super classes, and the
most specific declarations in the super interfaces (those not declared
again in a more specific interface). Methods further up are reached by
following `implements` and `overrides` links on.

For Java, a method overrides or implements a method of a super type with
the same name and descriptor that is neither `private` nor `static`, if
it is `public` or `protected`, or package-private in the same package.
Constructors, static initializers and static methods override and
implement nothing.

A class may implement an interface method with a method it inherits from
a super class that does not implement the interface itself, as in `class
Product extends LabelBase implements Labeled`. Then the link leads from
the inherited method (`LabelBase.label()`) to the interface method
(`Labeled.label()`), here `implements`, and carries the attribute `via`: the keys of the
classes through which it implements it (here `Product`), sorted. A call
of the interface method reaches the inherited one only on objects of
these classes and their subclasses.

A framework may put a class's method in the place of an interface method
that the class does not implement itself: a fragment of a Spring Data
repository comes before what the repository inherits from its other
interfaces. The class's method then `implements` that method too, with
the repository interface as `via`.

A class of the map may inherit a method from a type outside the map, as
`interface MyConsumer extends Consumer<String>` inherits `accept(Object)`
from `java.util.function.Consumer`. Where code calls such a method
virtually through the class (`consumer.accept(x)` with a `MyConsumer`),
the map holds it as a `function` of that class with the attribute
`inherited`, so that the call has a `calls` link (with `dispatch: true`,
unless the class is `final`) and the methods of the map that override or
implement it can link to it. For Java, `inherited` lists the first super
class outside the map, unless it is `java.lang.Object`, then the
interfaces outside the map that the class and its super types in the map
implement, sorted; for a method of `java.lang.Object` that a class may
override (`equals`, `hashCode`, `toString`, `clone`, `finalize`), it is
`["java.lang.Object"]`. Since the code of these types is not in the map,
the link to an inherited method is `overrides` if `inherited` starts with
a super class (it may have code), and `implements` if it lists only
interfaces. An inherited method is no target of dispatch itself: a call of
it reaches the methods of the map that override or implement it, or code
outside the map. A class's inherited method overrides or implements the
nearest inherited method of its super types, if any, like any other
method.

A call may also name the outside type itself, as `gateway.charge(..)`
with a field of an interface `PaymentGateway` from a library that the
artifact bundles. If classes of the map extend or implement that type
directly, the map holds the type as a `unit` whose parent is the
`library` that contains it, with only its `kind`, and each method that
such calls name as an inherited method of it (`inherited` lists the type
itself). So the call has a `calls` link, and the methods of the map that
implement it link to it. If another source of the map holds the type as
a class of its own, with every one of these methods, the links lead to
those methods instead, and the type is not repeated.

The sources that hold the code of one application, such as the JARs of
its modules, are one code base for these links: a call that names a class
of another source leads to the method there, a method that a class
inherits from a class of another source is the method declared there and
no inherited method, and a method overrides or implements a method of
another source. A class that several sources hold counts for the first
source by id.

A lambda or method reference implements the method of a functional
interface without being declared in a class that implements it, as in
`Greeting g = () -> "hi"` or `Greeting g = this::name`. Its link is
`implements` with the attribute `lambda: true`, from the method that the
lambda calls (for Java, the lambda body, such as `lambda$m$0`, or the
method referred to) to the interface method, also an inherited one. Name
and descriptor of the two methods may differ: a lambda body takes the
values it captures as parameters too. A lambda's link has no `via`, and
only `implements` links carry `lambda`. Where a method implements or
overrides the interface method already, as a method reference to it
does, there is no second link. Which lambdas reach a given call is not
known without following the data, so a call of the interface method may
reach any of them.

### Copies between classes

A `copies` link says that code reads values from objects of one class and
writes them, unchanged or through one conversion, into objects of another
class, as a mapper between an entity and a DTO does. It is a fact read
from the code, not an estimate. Its attributes:

- `fields` (required): the pairs of fields, as objects with `from` (the
  field of the `from` class), `to` (the field of the `to` class) and
  `via`, the key of the method that converts the value on the way (as for
  `calls` links), if there is one; sorted by `from`, `to`, then `via`
  (a pair without `via` first), without repeats.
- `methods`: the keys of the methods whose code copies them, sorted,
  without repeats.

The `jar` analyzer reads copies from the bytecode: a value read by a plain
getter or from a field, passed to a plain setter, written to a field, or
passed to a constructor that stores the parameter in a field as it is
(such as the canonical constructor of a record). Fields belong to the
class that declares them. Copies within one class are left out.

## Inferences

Everything above is a **fact**: read from the sources, deterministically.
A map may also hold **estimates**, apart from the facts, in the optional
members `inferencers` and `inferences`. They are there only if the
configuration lists [inferencers](configuration.md); without them, a map
is the same, byte for byte, as one built without inference.

Readers MUST NOT present an estimate as a fact. A query or output that
answers with facts (elements, links, chains) ignores `inferences` unless
it is asked for them, and one that shows an estimate shows its value as
an estimate, such as `~ 0.83`.

### Inferencers

Each inferencer entry records an inferencer that the configuration listed
and what became of it. Entries are sorted by `type`.

| Member | Meaning |
|---|---|
| `type` | The inferencer type, for example `similarity` |
| `version` | The version of the plugin that provides the inferencer |
| `status` | `ran`: its estimates are in the map. `failed`: it failed or returned an invalid result, which was left out. |

### Inference entries

| Member | Meaning |
|---|---|
| `id` | The inference id: the [value id](encoding-and-ids.md#identifiers) of the array `[kind, elements, method]` |
| `kind` | `similar`: two elements are alike, such as a JPA entity and a DTO, or a table and a gRPC message. `family`: a group of elements that are alike, such as the versions of one record across technologies. `match`: two contracts that a [`matches`](#matching-contracts) link joins meet at run time, such as a folder that one system writes and another one reads |
| `elements` | The ids of the elements, sorted, without repeats; exactly two for `similar` and `match`, at least two for `family` |
| `value` | How strongly the method rates it, as an integer from `0` to `100`: hundredths of 1, shown as `~ 0.83` for `83`. It is a score of the method, not a probability, unless the method says it is calibrated. |
| `method` | The method that estimated it, as a name, such as `schema_matching` |
| `model` | The model or rule set the method used, with its version, so that a reader can tell estimates of different models apart |
| `attributes` | Further details of the estimate, as for elements (for example, which fields correspond) |

One method gives at most one estimate of a kind for the same elements.
An estimate must not lead to an element that is not in the map.

## Interaction concepts and contracts

Programs interact with each other, and with the world around them, in a
few ways that do not depend on the technology used. SDMap names them
**concepts**. A **technology** (such as HTTP or Kafka) implements one or
more concepts, and a **framework** (such as Spring MVC or OpenFeign) makes
a technology easy to use in code; frameworks are found by analyzers and
need nothing in this specification beyond the technology they use.

| Concept | Meaning | Returns | Contract type | Role `out`: code uses or sends | Role `in`: code offers or receives |
|---|---|---|---|---|---|
| `call` | a request that gets an answer | yes | `operation` | `requests` | `exposes` |
| `message` | a one-way message, to any number of receivers | no | `channel` | `publishes` | `listens` |
| `data` | stored data, shared through reading and writing | no | `dataset` | `writes` | `reads` |
| `trigger` | something outside the code starts it, such as a clock (what a human does is an `interaction`) | no | `trigger` | (the actor) | `handles` |
| `configuration` | the environment gives the code a value it needs | no | `config_source` | `requires` | `provides` |
| `interaction` | a human does something with the application, such as saving a form or viewing a page | yes | `interaction` | `uses` (a UI test or script in a human's place) | `offers` |

An element of a contract type is a **contract**. The links in the last two
columns are the **realization** links: each leads from code (usually a
method; for an `interaction`, also the element of a user interface that
offers it) to a contract of its concept, never from a contract. A contract
realized with role `out` and role `in` is a **bridge** between the code on
both sides, in one map or in several.

### Contract elements

Each contract has the attribute `contract`:

| Member | Meaning |
|---|---|
| `concept` | The concept of its type |
| `technology` | The [technology](technologies/README.md) that implements it, such as `http` |
| `namespace` | Where its address is valid, as the technology defines it (for HTTP, the service), or `null` if it is not known |
| `address` | Its canonical address, as the technology defines it, such as `GET /owners/{}` |
| `id` | The **contract id**: the [value id](encoding-and-ids.md#identifiers) of the array `[concept, technology, namespace, address]` |

The contract id does not depend on the source or the map, so analyzers of
different languages, in different maps and organizations, give the same
contract the same id. Facts that only the technology knows are in an
attribute named after the technology, such as `http`.

The **key** of a contract is its technology, its namespace (`-` if it is
`null`) and its address, separated by spaces, such as
`http - GET /owners/{}`. Within one source, a contract that code both uses
and offers is therefore one element with links of both roles.

The **name** of a contract is short. An event or message that a class
stands for is named after the class without its package (`OrderPlaced`,
`AfterSaveEvent<Order>`), a table or a stored routine without its schema
(`orders`), and a channel after its topic or queue (`shipments`), without
the technology. A call to another service is named after its method and
path (`POST /payments`), without the service; a method of a remote service
after its service and the method (`Greeter/Chat`), without the package; a
configuration source after its variable, property or file (`DB_URL`),
without the word for its kind. The key and the `contract` attribute hold
the package, the schema, the service, the kind and the technology. Names
are therefore not unique: tools tell contracts apart by their key or id.

A contract whose namespace or address an analyzer derived from
configuration values (see [Configuration values](#configuration-values))
has the attribute `resolved_from`: an array of `{"part": <"namespace" or
"address">, "key": <configuration key>, "file": <file>, "profile":
<profile>}`, sorted, one for each configuration value used.

### Matching contracts

Two contracts **meet** when code on one side can reach code on the other
through them. They meet for certain if they have the same contract id.

Some addresses are **patterns** that stand for many concrete addresses,
such as a folder whose file names vary or an HTTP path with a wildcard.
Their canonical syntax keeps apart where a variable part comes from: `{}`
for a value that the code computes or a variable of a path template, `*`
and `?` for the wildcards of a glob or path pattern, and a segment `**`
for any number of segments, including none. What each of them stands for
depends on the technology. A technology that allows patterns defines how
the spellings of frameworks map to this syntax, what its wildcards stand
for, and when two of its addresses **overlap**: some concrete address
matches both. The technologies [`file`](technologies/file.md) and
[`http`](technologies/http.md) do; `SdmapSpec.Pattern` implements their
rules.

Two contracts with different contract ids, of the same technology and the
same namespace (both `null`, or equal), and of the same concept or one
`data` and one `trigger`, whose addresses overlap by the rules of their
technology, are joined by a `matches` link, unless a constant path
segment of one does not fit the type of the path variable of the other
at its place (`http.variables`, `SdmapSpec.Pattern.variables_fit?/2`), such
as `GET /owners/new` and `GET /owners/{}` with an `integer` variable:

- it leads from the contract with the smaller element id to the one with
  the greater, so that one pair has one link;
- it carries `heuristic: true`, since the patterns only say that the
  contracts may meet;
- it carries `basis`: `pattern` if the whole patterns overlap, or
  `suffix` if only their ends do, as the technology defines it (for
  files, which systems mount under different paths).

A technology whose addresses name the service fully MAY say that a
contract of unknown namespace (`null`) meets contracts of any namespace:
then two contracts with different contract ids, of that technology, one
with namespace `null` and one with a namespace, of the same concept or one
`data` and one `trigger`, and with the same address are joined by a
`matches` link too, by the same rules, with `basis: namespace`. A
requesting side that cannot tell which service it reaches may reach any
service that offers the address. [`grpc`](technologies/grpc.md) says so
(reference implementation: `SdmapSpec.Contract.open_namespace?/1`).

How likely two such contracts are to meet at run time is an estimate: an
[inference](#inferences) of the kind `match`, not a fact of the link.

The `matches` links of a map are found once every analyzer that adds
contracts has run, by the rules of the technologies, so that every map
decides the same way whichever analyzer found the contracts. Analyzers
that read them, such as `ui`, run after that.

### Configuration values

Configuration often names what a contract's address or namespace is made
of: the topic behind `${topics.orders}`, the service name in
`spring.application.name`, the database in a JDBC URL. Configuration also
holds secrets. Analyzers therefore follow these rules:

1. An analyzer MAY read a configuration value to resolve a placeholder in
   the code or to derive a contract's address or namespace. **Values are
   not recorded; a derived address or namespace may be**, with its
   provenance in `resolved_from`. `config_property` elements never carry
   values.
2. The value of a **secret key** is never used: a key whose last segment
   (after the last `.`) contains, ignoring case, one of `password`,
   `passwd`, `secret`, `token`, `key`, `credentials` or `private`. A
   placeholder that names a secret key stays unresolved.
3. A value that a secret detection flags is never used.
4. Before anything is derived from a URL, its user info, query and
   fragment are removed.
5. A placeholder with a default (`${key:default}`) takes the configured
   value, otherwise the default. Placeholders in values and defaults are
   resolved up to a depth of 8. A cycle, a placeholder without value or
   default, or a deeper nesting leaves the address as written in the code,
   and the analyzer reports a warning.
6. A key with different values in different **profiles** gives one
   contract per distinct value; `resolved_from` names the profile.
   `default` stands for the configuration without a profile, and a
   profile's own value overrides it.
7. Only the snapshot is read: never environment variables, system
   properties or command-line arguments.

`SdmapSpec.ConfigValue` implements rules 2 and 4.

### Requirements on the environment

An artifact needs some configuration values from the environment it runs
in. Its **required interface** is the set of `config_source` contracts
that it `requires`: environment variables, system properties, command-line
arguments and files. A runtime environment (such as a container
definition) `provides` them; equal contract ids meet, as for every
contract. The namespace of a `config_source` is the application the
environment serves (for Spring, `spring.application.name`), or `null`.

Analyzers derive requirements from the packaged configuration and the
code, by the rules for configuration values, and never record a value:

1. A key is **required** in a profile if something reads it (code, or a
   placeholder in a configuration value that the profile uses) without a
   default, and neither the profile nor `default` gives it a value. Its
   `config_property` lists the profile in `required`.
2. A required key `requires` the environment variable that the framework
   binds it from, and `binds` every source the framework can bind it
   from (for Spring: the environment variable, the system property and
   the command-line argument).
3. A **secret key** is recorded with `secret: true`, never with its value.
   If its value consists only of placeholders (such as `${DB_PASSWORD}`),
   the analyzer reads only the placeholder names: the key `binds` the
   environment variables of those names, the names are keys of their own
   (with `secret: true`), and they are required unless a placeholder has a
   default. The default itself is never read. A secret key whose value has
   any other text is not required.
4. Files the application loads from outside the artifact are `file`
   contracts. A `requires` link to an optional file carries the attribute
   `optional: true`.
5. Code that reads an environment variable or a system property itself
   `requires` it; such links are found in the bytecode and carry
   `heuristic: true`, and `optional: true` if the code gives a default.

### Following a chain

A chain of interactions is followed like this:

1. Within code, follow `calls` links. At a `calls` link with
   `dispatch: true`, also go to every method that overrides or
   implements the called method, following `overrides` and `implements`
   links backwards, transitively: any of them may run instead. A reader
   may leave out the methods with code that the map shows the call cannot
   reach (see [Narrowing a dispatched call](#narrowing-a-dispatched-call)).
   The links out of a method are followed in the order of its code (see
   [The order within a method](#the-order-within-a-method)).
2. At a realization link with role `out`, go to its contract.
3. From the contract, go to the code of every realization link with role
   `in` that leads to a contract with the same contract id, or to one
   that a `matches` link joins it with, and go on there.
4. A `call` returns along the same way; a `message` does not (an answer is
   a message on a channel of its own); a `configuration` contract ends the
   chain.
5. A `data` contract ends the chain too, unless code `writes` it and a
   `trigger` stands for data arriving there: a `trigger` of the same
   technology, namespace and address, or one that a `matches` link joins
   it with. Then go on to the code that `handles` that trigger, as with
   a file that one system writes into a folder and another one is started
   by.
6. A `trigger` starts a chain, and so does an `interaction`: from it, go
   to the elements that `offer` it, and from them along their realization
   links with role `out`, such as the `requests` of a form. An
   interaction is also reached from what `uses` it, such as a UI test.
   After the elements that offer it, an interaction leads to the classes
   and data types it `carries`, by key: the information a person enters
   there or gets back.
7. Where a chain reaches a method (at a `calls` link, or from a contract
   with a realization link with role `in`), or leaves code through a
   contract or client with role `out`, it first passes the code that
   [intercepts](#cross-cutting-behaviour) that place: the `from` of each
   `intercepts` link to it or to an ancestor of it (for a contract, with
   the matching `side`; for a link with `scope`, only if the method is
   within that scope). Leaving code along a link with `clients`, it
   passes the code that intercepts each of those clients first, then
   that of the contract with `side: out`. They run from the outside in: by `stage`, then by
   `order`, then by element id; `before` and `around` before the place, the others after
   it, `after_throwing` only if it fails. Their code is followed like any
   other; code with a [step](#steps-of-a-control-flow) `proceed` runs the
   place and the code further inside there, and what it does behind that
   step after them. With `mechanism: proxy`, this holds only for a call
   that [passes the proxy](#calls-that-pass-a-proxy). Behind code with `proceeds: never`, neither the place nor the
   code further inside runs; with `proceeds: possible`, or where the code
   with `proceeds` is itself `heuristic`, they may run. Of two at the same
   `stage` and `order`, either may be the outer one, so each only may run
   where the other does not always proceed.
8. Where code `reads` or `writes` data with a `lifecycle`, the callbacks
   of each entity it names run there: the `from` of each `intercepts`
   link with `mechanism: callback` to that entity's class whose `event`
   is among the access's `events`. They run in their `order`; `before`
   and `around` before the access, the others after it. Their code is
   followed like any other, except that a `reads` or `writes` link of it
   with `entities` is followed only if they include an entity that the
   access names, and never where the code is reached otherwise.
9. An artifact that several applications contain is in the map once,
   though its code runs in each of them. Where that code uses or offers
   what each application has for itself (an event inside its process, a
   table of its database), it has a realization link of one type to the
   contract of each: contracts of one type, technology and address, each
   with the `source` of its application. A chain is in one of these
   applications if the element it starts at has that `source`, and
   behind a contract (rule 3) if the contract that the code there offers
   has it; otherwise it is in none of them. Of such links of a method, a
   chain in an application follows only the one to the contract of that
   application; it follows all of them if there is none, or if the chain
   is in no application, as one that starts in the shared artifact is.
   Code that intercepts a place (rule 7) runs in the application of the
   chain that passes it. A reader that goes backwards, from a contract
   to what sets it off, leaves out accordingly what the shared code
   receives in another application, and the code of that application.

### Calls that pass a proxy

A framework hands out a proxy in place of its object, so a call passes
the proxy if it is made on what the framework handed out, whatever the
class of the caller is. Where the caller's [`control_flow`](#control-flow)
is not `truncated`, the object of a `call` node (see
[below](#narrowing-a-dispatched-call)) tells:

- `this`, also where code hands it on (an inner class calls its outer
  object), and an object that a `create` node of the code makes: the call
  does not pass the proxy;
- an object from an injection point (`points` of an `injects` link), also
  through calls of methods outside the map (`provider.getObject()`): it
  passes the proxy, even if the caller is of the same class;
- any other object: a call from another class passes the proxy, one from
  the same class may.

A `calls` link stands for all its nodes: if only some of them pass the
proxy, the code behind it may run. Without such a control flow, a call
from another class passes the proxy, and one from the same class does not.

An `intercepts` link with `scope.objects` also asks for the class of the
object. The [narrowed call](#narrowing-a-dispatched-call) gives the
classes that it may be of where it runs the intercepted method, and for a
method entered through a contract, the `beans` of that link do. If all are
among the `objects`, the code runs; if none is, it does not; if some are,
or the map does not tell the classes, it may run.

### Narrowing a dispatched call

A `calls` link with `dispatch: true` stands for every call of the method
in the caller's code. Where the caller's [`control_flow`](#control-flow)
is not `truncated` and holds a `call` node for each of them, a node may
show which classes the object of the call can be of:

- with a `receiver`: that class and the classes below it;
- with `this: true`: the caller's class and the classes below it;
- with an object that comes from an injection point of the caller's
  class (the node's `on` leads to a field or method that an `injects`
  link names in `points`, directly or through calls of methods outside
  the map, see [Data flow](#data-flow-of-calls)): the `beans` of that
  point;
- with an object that every place shows being made (a `create` node or a
  lambda, also through `one_of`, what the called method returns, what is
  written to a private or final field without annotations, and the
  `objects` of a call or a field): those classes and lambdas alone. What
  a field gets from itself (`state = state.next()`) is what that call
  gives for the classes that the field holds otherwise, and for those that
  it gives in turn;
- with an object that comes from a field whose type gives the receiver
  type arguments: not the classes that implement or extend the receiver
  with other ones.

The object of a node is its `on`, with two exceptions for nodes with
`lambda: true`. A reference to a method of the object that it is called
on (`Port::run`, a node without `on`) runs on what the call that gets
the reference is made on. In the body of a lambda, a parameter is a
value that the lambda captures (the `from` of its node in the method
that creates it) or, for the first past those, what the call that gets
the lambda is made on there (`ports.forEach(port -> port.run())`). Where
the node of the reference or lambda has `receives`, the values there
count instead.

A class that can have objects (neither an interface nor abstract) runs
the nearest method with code that it declares or inherits; a bridge
method stands for the method of its class that it calls. A component
that represents several classes, as the bean of a Spring Data repository
represents its interface and the classes with the code of its fragments,
runs the methods of each of them: where one of them is among the classes
of a node, so are the others. The link
reaches the methods that its nodes reach together. Where a node would be
left without a method, nothing is known about the link, and rule 1 of
[Following a chain](#following-a-chain) holds as it is.

Only methods with code are left out this way. A method without code
that overrides or implements the called one, and the called one itself
if it has none, are followed in any case: such a method stands for
classes that the map does not hold, such as the proxy a framework makes
of a repository interface, and what the map says about it holds
whichever class runs.

A link that reaches one method this way reaches it for sure: a reader
that tells what may happen from what does happen counts it like a call
that is not dispatched.

A method may run on several objects where it is entered: each of its
`exposes`, `listens` and `handles` links may name the `beans` it is
called on. Where all of them do and no `calls` link leads to the method
(nor, dispatched, to a method it overrides or implements), only the
framework calls it, once on an object of each class that all these links
name. A node with `this: true` in it then runs the method of each of
these classes, and the link reaches each of those methods for sure too.

### The order within a method

What a method does, it does in the order of its code. A reader that
lists the links out of a method (its `calls` and its realization links)
places each by the method's [`control_flow`](#control-flow), where it
has one:

- a `calls` link at the first `call` node of the called method. The body
  of a lambda (a node with `lambda: true`) counts where the lambda is
  used: at the node it names as `runs`, or else at the first node that has
  that node as its `on` or among its `from`, if there is one, since the code writes a lambda where it hands
  it over, not where it runs. A node that lists the method as `handed`
  counts as a call of it, behind what the node does itself;
- a link with `lines` at the first place they give. On a line, that is
  the first `call` node that is not the node of one of the method's
  `calls` links: the call that does it, not one in its arguments. If
  every node of the line is such a node, it is the first one;
- a `calls` link without a node behind the `calls` link before it by
  `order`, and any other link without `lines` at the end.

A compiler repeats the body of a `finally` on every way out of the
`try`, the first copy before the `catch` blocks. Such code is placed at
its last copy, where the source has it: the last node on the same line
that calls the same method.

## Cross-cutting behaviour

Some code runs at many places without being called there: an interceptor,
a filter, an aspect, or what a framework does for an annotation such as
`@Transactional`. SDMap calls it **cross-cutting behaviour** and records
each place where it runs as an `intercepts` link. It is neither identity
(`represents`) nor realization: it is inserted into a flow that the code
of that place does not show.

Each `intercepts` link answers four questions:

| Question | Where it is recorded | Values |
|---|---|---|
| What runs? | `from` | the **advice**: the method that runs (an `@Around` method, `doFilter`, `preHandle` …), or, where it is not in the map, the interceptor's [component](#aspects) |
| Where? | `to`, and `side` for a contract | the **join point**: the execution of a method (the method, or a container for every method within it that the mechanism reaches); handling or using a contract (`side`: `in` or `out`); everything that goes through a client of the setup; an event in the life of objects of a class (`event`) |
| When? | `phase` | `before`, `after_returning`, `after_throwing`, `after` (in any case, as `finally`), `around` |
| How is it attached? | `mechanism`, `binding` | `mechanism`: `proxy` (the framework wraps the object; only calls on the object that it hands out pass it), `weaving` (woven into the code; every call passes it), `pipeline` (a chain of filters or interceptors at a contract or client), `callback` (the framework calls it at an event). `binding`: `annotation` (a mark at the place), `registration` (code or configuration names the place), `pattern` (a pointcut or path pattern), `global` (every place the mechanism reaches) |

Further attributes of the link:

- `event`: with `mechanism: callback`, the event, such as `persist`,
  `update`, `remove` or `load`. Where the same code runs at several
  events of the same place, such as a JPA listener method marked both
  `@PrePersist` and `@PreUpdate`, `event` is a list of at least two
  names, sorted and each once, and `phase` holds for all of them (where
  they differ, as for `@PrePersist` with `@PostUpdate`, `phase` is
  `around`). Readers ask whether a link has an event, never compare the
  whole value.
- `pattern`: with `binding: pattern`, the pattern as written, such as a
  pointcut expression or a path pattern. Secret detection runs on it; a
  pattern it flags is left out.
- `stage`: where in the course of a request or call it runs, from the
  outside in: `transport` (at the request itself, before a framework
  dispatches it, such as a servlet filter, a security filter chain or a
  gRPC server interceptor), `dispatch` (in the dispatcher, before and
  after the handler, such as a Spring `HandlerInterceptor`), `invocation`
  (at the call of the method, through a proxy or weaving, such as a
  transaction or an aspect) and `handling` (in the dispatcher, after an
  error or a result of the handler, such as an exception handler; shown
  innermost, next to the place it handles). Without `stage`, a link with
  `mechanism: pipeline` is at `dispatch`, any other at `invocation`.
  Readers put interceptors of an earlier stage outside those of a later
  one.
- `order`: the place among the interceptors of the same place and stage,
  where the code or configuration fixes it (lower first). It is never
  derived from the order in which an analyzer found them.
- `global: true`: as `binding: global`; kept for maps that use it alone.
- `heuristic: true`: the analyzer cannot tell statically whether it runs,
  such as for a pointcut that depends on the values passed.
- `proceeds`: whether the code goes on to what it intercepts, where it does
  not always: `never` (an `@Around` method without `proceed()`, a
  `@Before` method that always throws) or `possible` (it does so under a
  condition, or the analyzer cannot tell). Code that only checks something
  and throws where that fails has no `proceeds`. For `phase` `before` or
  `around`.
- `scope`: which methods, or which of their runs, the link stands for. It
  names one or more of:
  - `represented_by` (with `to` an `artifact`, `library` or `namespace`):
    attributes of a `component`; the link stands only for the methods of
    classes that a component with all these attribute values
    `represents`, such as `{"represented_by": {"framework": "spring"}}`
    for the Spring beans in a package, where a proxy reaches beans only.
  - `methods` (with `to` an `artifact`, `library`, `namespace` or `unit`):
    which methods count, by their `access`: `access_none` (sorted) leaves
    out a method with any of these values, `access_any` (sorted) keeps
    only a method with at least one of them, and `initializers: false`
    leaves out constructors and static initializers (for Java, the
    methods named `<init>` and `<clinit>`). A method without `access`
    (such as an `inherited` one) counts only without `access_any`. For
    example, a Spring class proxy reaches neither constructors nor
    `abstract`, `final`, `private` or `static` methods:
    `{"methods": {"access_none": ["abstract", "final", "private",
    "static"], "initializers": false}}`.
  - `objects` (with `to` a `function`): the keys of the classes for whose
    objects the interceptor runs, sorted. Several classes may inherit the
    method, and the interceptor runs only for some of them, such as an
    aspect with the pointcut `bean(orders)`. An object of another class
    runs the method without it.

  Without `scope`, the link stands for every method within its `to`, on
  objects of any class.
- Settings that hold for this place only, named after the framework or
  the concern, such as `transaction: {"propagation": "requires_new",
  "read_only": true}`.

A link without `phase` is read as `around`.

Analyzers follow these rules:

1. **Resolved, not evaluated.** A link names a place where the behaviour
   runs. Analyzers resolve patterns and global rules into links; readers
   never evaluate a pattern. The pattern is kept only as provenance.
2. **The coarsest place that is fully covered.** For the execution of
   methods, `to` may be a container: it stands for every method within it
   that the mechanism reaches, as `represents` does. `@Transactional` on a
   class gives one link to the class, a pointcut over a package one link
   to the package, with a `scope` where the mechanism reaches only some of
   its classes or methods. A method that a class inherits is not within the
   class: it gets a link of its own, with `scope.objects` where the
   mechanism does not reach every class that runs it. Contracts are always
   linked one by one. With
   `mechanism: callback`, a class stands for its objects, not its methods.
3. **Only reachable places.** With `mechanism: proxy`, a method that the
   proxy cannot reach (for Spring: `private` or `static` methods, and
   `final` methods of class-based proxies) gets no link. A link to a
   container that holds such methods names the ones it stands for in
   `scope.methods`, so that every reader counts the same methods. A call on the
   object itself does not pass the proxy; readers apply this when following
   a chain (rule 7 there).
4. **Never guessed.** A pattern, bean name or expression that an analyzer
   cannot resolve gives a warning, not a link.

### Concerns

The concern of an interceptor names what it is for. The list is open;
version 0.1.0 names: `transaction`, `security`, `caching`, `retry`,
`async`, `validation`, `error_handling`, `observability`, `rate_limit`,
`lifecycle` and `audit`. Other names match `^[a-z][a-z0-9_]*$`.

## User interfaces

A user interface is a contract between the application and a human. The
contract is the **interaction**, something a human can do: "save owner",
"find owners", "view owner details". Viewing is an interaction as well.
Screens, areas and their elements are **structure**: the places where an
interaction is offered. The same model holds for graphical (GUI),
terminal (TUI) and command-line (CLI) interfaces.

| Aspect | Where it is recorded |
|---|---|
| Structure: where an interaction is offered | `screen` › `area` › `ui_element`, `includes`, `offers` |
| Interaction: what a human can do | the `interaction` contract |
| Information: what goes in and what comes out | the interaction's `carries` links and the elements' `presents` links |
| Flow: where the human is afterwards | the interaction's `outcomes` and its `leads_to` links |
| Feedback: success, validation errors, messages | the `feedback` of each outcome |

Out of scope are permissions and roles (the human is a general actor),
appearance (layout, position, size, colours, CSS, themes), language
variants and accessibility. SDMap does not know appearance statically and
does not pretend to: structure is recorded abstractly, never as a
wireframe.

### Interactions

An `interaction` is a contract of the concept `interaction`. The
application offers it (`offers`, role `in`); a human uses it, and so may a
UI test or a script in a human's place (`uses`, role `out`). Its
namespace is the application, and its address is the most stable
declaration that the technology has, as each [technology](technologies/README.md)
defines it (for [`web`](technologies/web.md), the request it sends).
Offers with the same address are one interaction: the same form on two
screens, or a button and a key binding that do the same.

An interaction has the attribute `outcomes`: how it can end, sorted by
`name`, each name once.

| Member | Meaning |
|---|---|
| `name` | `ok`, `error` or `cancelled`, or another name that matches `^[a-z][a-z0-9_]*$` |
| `feedback` | What the human is told, sorted by `kind`, `side`, `key`, then `text`: `kind` (`message` or `validation`, or another name of the same form), `side` (`frontend` if the interface itself gives it, such as an HTML5 `required` field; `backend` if the code behind it does), `text` (a constant text, never one that the code computes), `key` (a message key, such as `owner.saved`), `heuristic: true` |
| `heuristic` | `true` if the outcome is inferred, such as a controller method that returns the same view when validation fails |

Whether two interactions of different technologies or maps are
equivalent (the same core or the same effects) is not identity; it may
later be recorded as an estimate.

### Structure

| Element | Key | Parent |
|---|---|---|
| `screen` | defined by the analyzer that finds it; for a screen that one document of the artifact describes, the key of the document's file, such as `templates/owners/ownerDetails.html` | the artifact, or the library in it that holds the document |
| `area` | the key of its screen or area, ` > ` and its local name; for a shared area, the key of the file that defines it, ` > ` and its name, such as `templates/fragments/layout.html > nav` | its screen or area; for a shared area, the artifact or the library in it that holds the file |
| `ui_element` | the key of its screen or area, ` > ` and its local name | its screen or area |

A **local name** is the most stable name the technology gives: an id, a
name, a field binding, the message key of its label (such as
`menu.findOwners`, which stays when the text changes) or a constant
label, prefixed by the element's
kind, such as `button save`. Without one, it is the kind and its rank
among the siblings of the same kind, from 1, such as `button 2`. If
siblings would have the same local name, the first in the source keeps
it, and each later one gets its number among the siblings of that name,
from 2, in parentheses: `button save (2)`, `button save (3)`; if such a
name is taken already, the next free number. So a new sibling of another
name or kind changes no key. Keys never contain counters of the
analysis, such as the order in which files were read.

Screens, areas and UI elements have the attribute `ui`:

| Member | Meaning |
|---|---|
| `kind` | What it is, matching `^[a-z][a-z0-9_]*$`, such as `page`, `window`, `dialog` (screens); `form`, `navigation`, `menu`, `toolbar`, `step`, `fragment` (areas); `button`, `link`, `field`, `select`, `checkbox`, `menu_item`, `key_binding` (UI elements) |
| `label` | Its label, only where it is a constant text. Secret detection runs on it; a label it flags is left out |
| `label_key` | The message key of its label, such as `owner.lastName` |
| `source_order` | Its rank among the children of its parent in the source, from `0`, without gaps or repeats. It is the order of the source, not the order on screen |
| `location` | Where it is declared: `path` (the file's path in its source, as its attribute `path`), `line` and `column` (from 1) |
| `conditional` | `true` if it is shown only under a condition, such as `th:if` |
| `repeated` | `true` if it is repeated for the items of a list, such as `th:each`; it is recorded once |

The structure is a superset: an element that is conditional, repeated or
hidden by a style is recorded as offered.

A part that several screens show, such as the navigation bar of a
layout, is one **shared area**, recorded once; each screen that shows it
`includes` it, and its offers exist once. A screen `represents` the
template it is made of (see [Representation and views](#representation-and-views)),
so that a `renders` link of a controller method leads to the screen in a
view of the layer `ui`; the templates of layouts and fragments are shown
through the areas they define.

### Flow

Screens are the states of the flow, and interactions its transitions. An
`interaction` `leads_to` the `screen` or `area` that a human is on after
it ends with one of the link's `outcomes` (sorted, each one of the
interaction's outcomes). A link inferred from code, such as from a
controller's redirect, has `heuristic: true`. An outcome with no
`leads_to` link leaves the human where they are, or its next state is not
known.

The flow is nested: an area can be a state of its own, such as a step of
a wizard, and an outcome may lead to it. A viewer that zooms into a
screen shows the flow within it, as with composite states in UML. The
flow holds only what analyzers recognize.

### Information

An interaction carries its input and output as a structure, as an
operation carries its request and response: it `carries` each `unit` or
`data_type` whose fields it takes from the human or gives to them, such
as the model object of a form. The elements of the structure point to
the fields: a `screen`, `area` or `ui_element` `presents` each class or
data type whose fields it shows or edits, such as an input field bound
to a field of the form's object, or a page that shows an owner's
address. Fields are not elements; they are named by paths, so that a
field shown on a screen can be followed to the column it is stored in.

A `carries` link from an interaction has these attributes, and no
`role`:

| Member | Meaning |
|---|---|
| `input` | The fields that the interaction takes from the human, such as those of the form it submits |
| `output` | The fields that it gives to the human, such as those of the screen it shows |
| `name` | The name by which the user interface knows the object, such as the model attribute `owner` |
| `heuristic` | `true` if the link is inferred, such as from a name |

A `presents` link has these attributes:

| Member | Meaning |
|---|---|
| `shows` | The fields that the element shows |
| `edits` | The fields that the element lets the human change |
| `errors` | The fields whose validation errors the element shows, such as a Thymeleaf `th:errors` of a form's object |
| `object_errors` | The validation errors of the object as a whole that the element shows: `all` (every error of the object, of its fields and of the object itself, such as Thymeleaf's `th:errors="*{*}"`) or `global` (only the errors of the object that belong to no field, such as a failed check across fields or a conflict with a change made meanwhile; Thymeleaf's `#fields.hasGlobalErrors()`). Frameworks tell field errors from object errors in the same way (Spring's `Errors`, JSF's `h:messages globalOnly`, form-level validators of web frameworks); `all` includes `global` |
| `heuristic` | `true` if the link is inferred, such as from the name of an input field or from an expression; often the case |

A link has `input` or `output` (`carries`), or a non-empty `shows`,
`edits` or `errors`, or `object_errors` (`presents`). An empty `input` or `output` stands for the object
as a whole, whose fields are not known. One link holds both directions,
since an edit form shows and takes the same object, and there is at most
one link of a type between two elements.

A **field path** names a field of the class, declared or inherited, as
in the `fields` of a `maps` link (`lastName`), and fields of the object
in it after a `.` (`price.amount`); a step through a collection or an
array goes on with the type of its items (`pets.name` for the names of an
owner's pets). A path is made of parts without `.` and white space,
joined by `.`. Each list is sorted, without repeats. Field paths name
fields, never their values.

**Down to the column.** A column of a `dataset` is reached from a field
through the `fields` of a `maps` link, after the `copies` and `derives`
links that lead from the carried class to the mapped one, such as from a
form object to its entity. An element `presents` the column if one of its
paths leads to that field, and an interaction carries it if one of its
paths does. The impact of a change of a column thus names the
interactions that take or give it and the elements that show or edit it.

The same holds for every technology. The options and arguments of a
command line are UI elements that `presents` the fields of the command's
class, and the command's interaction `carries` that class.

### Embedded code

A document of a user interface can contain code of another language, such
as a `<script>` block, an `onclick` attribute or a `<style>` block in
HTML. The analyzer of the document does not interpret it; it marks it
with the attribute `embedded_code` of the screen, area or UI element that
holds it, so that an analyzer of that language can parse it later as if
it were a file of its own:

| Member | Meaning |
|---|---|
| `language` | The language of the code, such as `js` or `css` |
| `kind` | `script` (a block of code), `handler` (an event attribute, such as `onclick`), `style` (a block of style rules), `style_attribute` (a `style` attribute), `external_script` or `external_style` (a reference to a file) |
| `attribute` | For `handler` and `style_attribute`, the attribute's name |
| `path`, `offset`, `length` | The file and the bytes of the code in it, as they are in the file (for an attribute, its value without quotes and before character references are decoded); for a reference, the bytes of the reference |
| `line`, `column` | Where the code starts, from 1 |
| `src` | For a reference, its target as written, without user info, query and fragment. A target outside the artifact is never loaded |

The code itself is never copied into the map. Entries are sorted by
`path`, `offset`, then `kind`.

The analyzer of a language has the language's name as its type, such as
`js`. It reports what it cannot analyze of the code marked in its
language, with `script_not_analyzed` or `style_not_analyzed` and its own
type as `analyzer`. The analyzer that marks the code reports these only
if the build has no analyzer of that language (one that SDMap knows and the
configuration does not exclude), so that a diagnostic never stays behind
for code that was analyzed, and code that no analyzer reads never goes
unreported.

### Diagnostics

What an analyzer cannot recognize in a user interface must not vanish
silently: an interaction that only a script creates would be missing
without a trace. Screens and areas therefore have the attribute
`diagnostics`, sorted by `path`, `line`, `column`, `code`, `analyzer`,
then `detail`:

| Member | Meaning |
|---|---|
| `code` | What it is, matching `^[a-z][a-z0-9_]*$`: `malformed_markup`, `script_not_analyzed`, `style_not_analyzed`, `unresolved_address` (an address that cannot be resolved statically), `unknown_dialect_attribute`, `external_resource` (a reference that is not loaded), `runtime_ui` (interface built at run time from data), `limit_exceeded` (a size or depth limit stopped the analysis), `unserved_request` (a request that no code of the map serves, also one whose constant path does not fit the types of the path variables of the only patterns that would serve it, such as `/owners/new` for an `integer` variable; see [UI flow](#ui-flow)), `unresolved_fragment` (a part included from another document, such as a template's fragment, that cannot be resolved statically or that no document of the artifact defines), or another code |
| `analyzer` | The analyzer that reports it |
| `path`, `line`, `column` | Where, if known |
| `detail` | A short constant text, such as the name of the attribute or an expression as written. Secret detection runs on it; a detail it flags is left out |

A diagnostic in a shared area is recorded once, at the area. Diagnostics
are facts about the input, the same for every build of it; problems of a
run, such as a failing analyzer, are reported apart from the map. A later
analyzer may add diagnostics to a screen or area that an earlier one
found; they are joined with those it has, without repeats.

### Recognition

Analyzers answer, for each technology, the same three questions: what can
be operated (an element with an event: a click, a key, a submit, a
command), where (on which screen, in which area, under which command), and
what it is bound to (a request, a method, a command handler). Plugins
deliver these **offers**; the interactions, their outcomes and the flow
are built from them in the same way for every technology. The answers
come from one of four sources:

- a declaration, such as markup, an annotation or a routing table
  (exact);
- a registration in code of the form "on event X, call Y" (usually
  exact);
- a convention or a switch over strings (heuristic, marked
  `heuristic: true`);
- an interface built at run time from data or configuration: this cannot
  be recognized, and the analyzer reports a `runtime_ui` diagnostic
  instead of inventing it.

## Representation and views

A `represents` link says that one element stands for another one in a
higher layer of abstraction: a Spring bean (`component`) represents its
class. An element represents the element it links to **together with all
its descendants** (a class with its methods and nested classes). An element
can represent several elements, and each element is the `to` of at most
one `represents` link. The one exception is a `template` or
`resource_file` whose document only defines fragments (such as a layout):
each fragment (`area`) of it represents the file, so that what starts
from the file finds every fragment. A representing element can itself be represented,
so representers form **chains**: a gRPC service represents a Spring bean,
which represents a class. Following representers never leads in a circle.
The layers of representing elements are the map's **abstractions**.

A **view** shows a selection of layers and of abstractions (see the
configuration's [`views`](configuration.md#views)). An element is in a view
if one of its layers is selected, or if it has no layers; a representing
element is in it only if, in addition, one of its layers is a selected
abstraction. A client that a link names in `clients` is in every view
that selects one of its layers, so that what intercepts it still runs on
the calls through it; unless it is in the view by the rule before, it
shadows nothing. Representing elements in the view **shadow** what they
represent:

1. The **shadower** of an element that is the `to` of a `represents` link
   is the last element in the view on the chain of its representers (its
   representer, that one's representer, and so on): the highest selected
   abstraction wins, and a representer that is not in the view passes the
   element on to the representers above it.
2. An element is shadowed if it, or its nearest ancestor that has a
   shadower, has a shadower. It is then shadowed by that shadower. An
   element's own shadower comes first: if a Spring bean represents a
   class and a setup component represents one `@Bean` method of it, the
   method is shadowed by the setup component and the class's other members
   by the bean.
3. Shadowed elements are not shown.
4. A link with an end in a shadowed element is shown with that end moved to
   the shadowing element. A link whose ends then are the same element is
   not shown, and links that then have the same type and ends are shown
   once.
5. The `represents` links themselves are not shown.

A viewer that offers several views shows each on its own, laid out for the
elements that it shows.

### Identity and realization

`represents` is **identity**: the representer is the same thing as what it
represents, seen at a higher level (a bean *is* its class). The
[realization links](#interaction-concepts-and-contracts) say instead that
code **realizes** a contract that the map has as an element of its own (a
method serves an `operation`, listens on a `channel`, handles a
`trigger`). A contract is never represented, so it is never shadowed: it
stays in every view that shows it, and its realization link moves with its
method to the method's shadower like any other link.

### Levels

A viewer may show a representing element with its **levels**: its own,
then, down its chain, the elements it represents (the next level), what
those represent, and so on. Each level is named after the layers of its
elements that the level above does not have, such as `java` below a Spring
bean. On its own level, a representing element shows the contracts that
the methods of the code it represents realize, then those methods' public
operations that realize none; private members show only on the lower
levels. Which level is shown is the viewer's choice, per element, and a
viewer shows the highest one by default.

## Order

A map is written in a fixed order, so that equal maps are equal bytes:

- `sources` sorted by `id`;
- `elements` sorted by `id`;
- `links` sorted by `from`, then `type`, then `to`;
- `inferencers` sorted by `type`, `inferences` by `id`, and the `elements`
  of each inference sorted;
- `layers` of each element sorted.

Strings are compared by their UTF-8 bytes. Duplicates are not allowed.
