<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# Changelog

All notable changes to `sdmap_jar` are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- The control flow of a method says what it starts in parallel
  (`pool.submit(…)`, `CompletableFuture.supplyAsync(…)`, `thread.start()`,
  parallel streams) and where it waits for it (`f.get()`, `join()`). The
  code of a thread stands where the thread starts, not where it is made.
- Code that never runs no longer shows as certain: of a thread that is not
  started, a `FutureTask` that is not run, a queue that nothing reads, a
  `CompletableFuture` that nothing completes, or an own `Executor` that
  drops its tasks. What runs only after a failure (`exceptionally`) is
  possible.
- The action of a `CyclicBarrier` in a field runs at `await()`, and a task
  that a method gets and forks (`task.fork()`) runs its `compute()`.
- A call of the JDK on an own subclass of its types reaches only the
  methods that it runs: `execute` of an own `ThreadPoolExecutor` its
  `beforeExecute`, not its `terminated`. A task whose class is known and
  that surely runs (`pool.submit(new Job())`, `new Mailer().start()`) is
  no longer only possible.
- A call on an object that comes out of a `Future`, a `CompletableFuture`,
  a queue, an atomic reference or a map leads to the classes that the code
  puts there, also where a helper method or a lambda fills it, instead of
  every class with the method.
- The control flow of a method keeps up to 5,000 steps instead of 500. The
  warning `truncated_control_flow` names each method that has more.
- Where a collection, an array or a static field holds only certain
  objects (`ports.add(new PortA())`), a call on one of them leads to the
  classes of these objects instead of every class with the method. The
  fields of a class name them as `objects`.
- Methods that Java runs by itself are linked with `handed: true` where
  they have an effect: `toString` for `"" + order`, `equals`, `hashCode`
  and `compareTo` in collections, the methods of serialization,
  `getMessage` of the exceptions that a `catch` gets, and the static
  initializer of a class that a method uses.
- Calls by reflection lead to the code that they name with constants:
  `Order.class.getMethod("save").invoke(order)`, `MethodHandle`,
  `Class.forName("a.Order")…newInstance()`, the methods with an annotation,
  the operations of a registered management bean, the handler of a proxy
  and the providers that `META-INF/services` names for a `ServiceLoader`.
- A call on a field whose object of the JDK or a library holds code of the
  source (`new Thread(this::work)`, `ThreadLocal.withInitial(…)`, listeners
  of a `PropertyChangeSupport`, `first.andThen(second)`) may run that code,
  and so may a call that gets it from a field or in a collection
  (`names.sort(ORDER)`, `pool.invokeAll(List.of(new Job()))`): `calls`
  links with `handed: true`. Code in an array or in a list in a map is
  found like code in a list.
- An object handed over as a `Runnable`, `Callable`, `Comparator` or
  another common type of the JDK is linked only by the methods of that
  type.
- A call on a lambda or method reference that the same method makes
  (`Runnable r = () -> a(); b(); r.run();`) names its code.
- A lambda that a method only stores or gives to code that never calls it
  is possible instead of certain, and one given to a stream that is read
  later says where it runs.
- Control flows name the copies that javac makes of a `finally` block and
  of the `close()` of `try (…)` (`cleanups`).
- Control flows show a switch as the source has it: `case "one"`,
  `case RED` and `case Circle` instead of `hashCode()`, `equals()`,
  `ordinal()` and `case 0`, without the default that javac adds for
  complete cases. Conditions name `&`, `|`, `^` and arithmetic
  (`i % 2 == 0`). A condition that only computes `true` or `false` is no
  decision any more; a return of one has it as its `text`.
- Control flows go on from a `throw` in the `catch` of the same method, and
  end at `System.exit` and at calls of methods that always throw. Code that
  nothing reaches behind such a call gets no edges and no `calls` links.
- A call on what a static field keeps
  (`static final Map<String, Runnable> JOBS`, `JOBS.get(key).run()`) gets
  `calls` links to the lambdas and objects there, like one on a field of an
  object.
- A call through a library type on a field, or on what the collection in
  the field gives (`handlers.get(key).accept(event)`), gets `calls` links
  to the lambdas and method references that the code keeps there:
  assigned to the field, added with `add` or `put`, or passed by a
  caller for a parameter that the class stores. One is a plain call; of
  several, each link has `handed: true`.
- The `write` nodes of control flows name what they store (`value`).
- Control flows mark calls into the Java platform (`standard_library`) and
  what holds only plain values (`plain_result`, `plain_parameters`).
- `constructor: true` on the nodes of a control flow that call or refer to
  a constructor.
- The attribute `containers` of an artifact: what the collections, maps,
  `Optional`, `Stream` and futures of the JDK that its code names hold.
- Every file that an artifact ships besides its classes is a
  `resource_file` of the layer `resources` (key, `path`, `size`, `sha256`,
  `media_type`), as `spring` found them before, also in JARs without
  Spring.
- The connector opens a JAR once for an analyzer, which then reads its
  files by their names (`file_reader/1`); analyzers of file contents,
  such as `html` and `js`, no longer read JARs themselves.
- The attribute `steps` of a method marks the calls that walk the
  elements of a loop, the null check that `javac` adds before a method
  reference, and where the method creates an object one attribute after
  the other (`creation`), and the chains of operators of a stream, with
  `forEach` and `removeIf` of a collection (`chain`, `SdmapJar.Streams`);
  a call by reflection has `indirect: true`.
- Calls that the bytecode does not name: a method that hands an object of
  one of its classes to code outside the source (`executor.execute(new
  Task())`, `new Mailer().start()` for a `Thread`, `this` given to a
  registry) gets a `calls` link with `handed: true` to each method of the
  object that the code there may call, the ones that override or implement
  a method of a library type; the node that hands it over names them as
  `handed`. A call through a library type on an object the method creates
  (`Supplier<String> names = new Loader(); names.get()`) is a plain call
  of the method of the class. Calls that read or set a property by its
  name hand nothing over, and plain getters and setters are not handed.
- Control flows name the values that a lambda captures (`from`) and the
  object that a method reference is bound to (`on`).
- The `jar` sources of one map are joined: a call that names a class of
  another source gets its `calls` link to the method there, with
  `dispatch` and, in the control flow, the method and `receiver` as inside
  one JAR; a method inherited from a class of another source is the method
  declared there; and a method that overrides or implements a method of
  another source gets its link. Entries of one module then lead to what
  another module does. A class that several sources hold counts for the
  first source by id.
- Control flows name the object each call is made on and what each
  parameter is given (`on` and `from`), so that outputs can tell which
  value goes into which object.
- Fluent setters, such as the methods of a builder, have the attribute
  `fluent` with the field they set; also those that return `self()`
  (Lombok's `@SuperBuilder`) where every `self()` of the archive returns
  `this`, and those that add one element (`adds`, Lombok's `@Singular`).
- Constructors have the attribute `stores`: the parameters they store as
  they are in fields of their class.
- Control flows give the value each `return` returns (`value`).
- The analyzer reports its progress over the sources through `progress`
  in its input, and over the classes and libraries of each through `nested`, for the
  progress bars of `sdmap run`; its result does not depend on it.

### Changed

- A lambda that nothing can run has no `calls` link any more: one given to a method that does not use it
  (`ok.fold(v -> a(), e -> b())`), added to a private or package-private
  collection that no code reads, or in a stream that no call ends. What
  lies behind it was shown as possible.
- What the code keeps behind a type of a library is found for objects of
  its own classes too, not only for lambdas (`handlers.put(key, new
  Audit())`), and also in a collection built in place (`Map.of(…)`), in
  the constants of an enum, as the result of a method, as the elements
  that `forEach` hands to a lambda, and where a method passes the object
  to one that calls it.
- A method reference on an object (`repository::save`) calls the method on
  the class of the object, as a call on it does. Compilers before Java 23
  name the class that declares the method, so the repository was missing.
- Control flows show string constants as Java writes them (`"open"`, cut
  after 200 characters) in conditions, the data flow and the `arguments`
  of a call; before, they stood as `"…"`.
- The analyzer makes code elements of the new types `namespace`, `unit`
  and `function`, and gives each function its `kind` (`method`,
  `constructor` or `static_initializer`).

- The analyzer reads the bundled libraries of an artifact in parallel; its
  result and the order of its progress do not change.
- Renamed the Mix application `sdm_jar` to `sdmap_jar` and its modules from
  `SdmJar` to `SdmapJar`.

- A method that implements a method without code (an abstract or
  interface method) is linked to it by `implements` instead of
  `overrides`; `overrides` now stands only for methods with code.
- The ZIP reader, class file parser and properties reader moved to the
  library `sdmap_java_archive` (`libs/java_archive`), so that framework
  plugins can use them. `SdmapJar.Zip`, `SdmapJar.ClassFile`,
  `SdmapJar.Descriptor`, `SdmapJar.ModifiedUtf8` and `SdmapJar.Properties` are now
  `SdmapJavaArchive.*`. The analyzer's results are unchanged.

### Added

- Calls in control flows that are made on `this` have `this: true`
  (see the spec).
- Calls that name an interface or class of a bundled library, which
  classes of the artifact implement or extend directly, reach those
  classes' methods: the type is in the map, in its library, with the
  called methods as inherited ones (or, if another source of the map
  holds the type, the links lead there).
- Dispatched calls in control flows name their `receiver`, the class the
  code calls the method on, where it differs from the method's class.
- The class body of an enum constant is named after the constant (`ADD`
  instead of `1`).
- The class attribute `type_parameters` names a generic class's type
  parameters (see the spec).
- Calls in a method's `control_flow` carry the number constants and class
  literals they are given as `arguments` (see the spec).
- `copies` links between the artifact's own classes whose field values
  code copies into each other, with the pairs of fields (`fields`, with
  `via` for a conversion) and the methods that copy them (`methods`).
  Getters and setters count only where they are plain accessors.
- Fields get `generic_type`, methods `generic_parameters` and
  `generic_returns` (such as `java.util.List<com.example.Pet>`), each only
  where it says more than the erased type, and methods get
  `parameter_names` where the class file names every parameter.

- Lambdas and method references implement interface methods of the
  artifact: an `implements` link with `lambda: true` leads from the lambda
  body, or the method referred to, to the interface method, also one
  inherited from a library type. A dispatched call of the interface method
  may reach them.

- A virtual call of a method that a class of the artifact inherits from a
  library or the JDK (such as `accept` of an interface that extends
  `Consumer`) leads to a new `method` of that class with the attribute
  `inherited`, marked `dispatch: true`. The methods of the artifact that
  override or implement it link to it, so the map follows such calls to
  them.

- The public API of each artifact as `java` contracts: an `operation`
  for each public or protected method and constructor of a public class,
  exposed by the method, with the attribute `java` (`access`, `static`,
  `deprecated`, and `exported` from the module descriptor). The artifact
  records the name of its Java module (`module`).
- The `call` nodes of `control_flow` name the method the call resolves
  to, as `calls` links do, and carry `dispatch: true` where the `calls`
  link does.
- `overrides` links from each method to the nearest methods it overrides
  or implements, among the artifact's classes, with `via` where a class
  implements an interface method with a method it inherits.
- `calls` links resolve calls as the JVM does: a method inherited from a
  super interface (a default method) is found, not only one inherited from
  a super class. Calls that may reach an overriding method at run time
  carry the attribute `dispatch: true`. A call that resolves to several
  equally specific default methods is reported as the warning
  `ambiguous_call`.
- The attribute `control_flow` on each method with code: its control flow
  read from the bytecode, as a graph in the terms of a UML activity. The
  option `control_flow` (default `true`) switches it off.
- Without a `pom.properties`, the artifact's coordinates come from Spring
  Boot's `META-INF/build-info.properties` (`build.group`,
  `build.artifact`, `build.version`), which Gradle builds often have.
- Class attributes `generic_super` and `generic_interfaces`: the super
  class and interfaces with their type arguments, from the class's generic
  signature, where they differ from `super` and `interfaces`.

- The `property` attribute on methods that are plain getters or setters of
  a field of their own class, including the accessors of record
  components (see the specification).
- EARs (layout `ear`): an archive with `META-INF/application.xml`, or with
  a `.war` at its top level and no `BOOT-INF/classes/` or
  `WEB-INF/classes/`. Its modules (`.war`, `.jar` and `.rar` at its top
  level) and the JARs in `lib/` become `library` elements; its classes are
  not read.
- `calls` links carry the attribute `order`: the rank of the call among the
  caller's calls, by first occurrence in its bytecode.
- The artifact's attribute `spring_boot_version`, from the manifest's
  `Spring-Boot-Version`.

- Connector `jar`: delivers a JAR file for the snapshot, checking a pinned
  `sha256:` revision.
- Analyzer `jar`: reads plain, Spring Boot and WAR layouts; finds the
  artifact, bundled libraries with Maven coordinates, packages, classes,
  methods, annotations and fields, `calls` (including into lambda bodies)
  and `references` between the artifact's own code.
- Defensive in-memory ZIP reader with limits against oversized archives and
  decompression bombs, and a class file parser that reports malformed input
  instead of failing.
- The analyzer applies when there is a source of type `jar`, so it starts
  without being listed in the configuration.

### Fixed

- The parameters of a lambda or method reference that a method of the JDK
  gets are what that method gives them: `b` in
  `first.thenCombine(second, (a, b) -> b.run())` comes from `second`, not
  from `first`. The node of the lambda names them as `receives`. A
  collection that the method fills itself (`ports.add(new PortA());
  ports.forEach(Port::run)`) tells the objects, too.
- A method reference (`api::run`) of a method that may be dispatched now
  has `dispatch: true` in the control flow, as its `calls` link has, so
  that activities follow it to the implementations like a call.
- A cycle of super classes in malformed bytecode no longer makes the
  resolution of calls loop forever.
