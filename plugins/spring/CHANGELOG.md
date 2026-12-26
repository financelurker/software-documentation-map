<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# Changelog

All notable changes to `sdmap_spring` are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Changed

- Aspects, `@Transactional`, `@Async` and the other concerns also have links
  to the methods that beans inherit, `default` methods of interfaces
  included, as Spring applies them. If one does not hold for all the beans
  that run the method, the link names their classes (`scope.objects`).
- `@Around` advice says whether it calls `proceed()` always, under a
  condition (`proceeds: possible`) or never (`proceeds: never`), also in a
  lambda or a method that it hands the join point to; `@Before` advice that
  always throws never goes on.
- `@AfterReturning` advice has no link to a method that always throws, or
  that never returns what the advice takes (`returning`).

- The links of `@Aspect` advice follow what Spring 7 was measured to run for
  315 pointcuts. New are among others `!`, `&&`, `||` and annotations inside
  type patterns, `throws`, type arguments, annotation values, `args(Number)`
  for an `Integer`, named pointcuts, abstract pointcuts and advice of a
  super class, aspects that `@Import` makes beans, and nested classes.
- `this`, `target`, `@target` and `args` give sure links where the classes
  decide, and heuristic ones where the run does, such as `args(String)` for
  an `Object` parameter. Before, the first were heuristic and the second
  missing. If every method of a class is possible, one heuristic link goes
  to the class.
- A pointcut that names an unknown one is linked as possible where the rest
  of it matches, and one with `cflow`, `if()` or another designator that
  Spring AOP does not support links nothing: Spring never runs the advice.
- A class that `@Import` names is a bean, and the bean of a nested class has
  Spring's name (`orderService.Part` instead of `part`).
- SQL, URLs and other texts are followed through any number of methods
  instead of five.
- The class of a published event and an entity's object are found up to 20
  callers up instead of five.
- The SQL that a method reference gets
  (`List.of("delete from a").forEach(jdbc::execute)`) and the entity whose
  class a caller passes (`load(Order.class)` with
  `<T> T load(Class<T> c) { return em.find(c, 1L); }`), for JPA, Hibernate,
  Spring Data JDBC and Neo4j. Before, these effects were missing, as was
  that of `orders.forEach(this::store)` with `store(Object o)`.
- An injection point of a super class names the bean that arrives there in
  the class: a constructor parameter that goes on with `super(service)` has
  the field of the super class that keeps it, and `Service<T> service` of
  `Crud<T>` gets the `Service<Order>` in `Orders extends Crud<Order>`.
  Before, two controllers with one super class each had the effects of
  the services of both.

- Every entry that runs an inherited method names the classes of its beans
  (`beans`), not only an event listener: HTTP endpoints of Spring MVC and
  JAX-RS, scheduled jobs, startup methods, message listeners and file
  triggers. Beans of `@Bean` methods and of Spring XML count too.
- An endpoint may be a default method of an interface that the controller
  implements (`@GetMapping default ...`). Before, it was missing.

- More contracts have short names: an HTTP call to another service is
  named after its method and path (`POST /payments` instead of
  `payments POST /payments`), a gRPC method without the package of its
  service (`Greeter/Chat`), a configuration source without the word for
  its kind (`DB_HOST` instead of `env DB_HOST`). Keys, ids, links and the
  attributes `contract` and `http` are unchanged.
- Contracts have short names, as the specification asks: an event channel
  is named after its class without the package (`OrderPlaced`,
  `AfterSaveEvent<Order>` instead of `spring_event org.example.OrderPlaced`),
  a messaging channel after its topic or queue without the technology
  (`orders` instead of `kafka orders`), a table and a stored routine
  without the schema. Keys, ids, links and the attribute `contract` are
  unchanged.
- The object given to `persist`, `save` and the like of the `EntityManager`,
  Hibernate, `JdbcAggregateTemplate` and `Neo4jTemplate` is followed through
  all Java code, as events are: `store(new Order())` with
  `void store(Object o) { em.persist(o); }` writes the table of `Order`, and
  `ok ? new Order() : new Invoice()` writes both. Before, such a write was
  missing.
- Method references count as calls: `orders.forEach(em::persist)` and
  `orders.forEach(repository::save)`.
- A URL, a table, a resource or a part of a Cypher query belongs to the
  method that decides it: if a method takes it as a parameter, the link
  and its line are those of the caller that passes it, so that two callers
  of one helper no longer share their effects. What the method says itself
  stays with it.
- The tables that the schema files of a module create (`schema.sql`,
  `schema-<platform>.sql` in a JAR that an application bundles) belong to
  the database of that application, as the tables of its entities do: a
  `dataset` in the namespace of each application that bundles the module
  (`SdmapSql.homes/2`), as a child of that application. Before, they
  stood in a namespace of the module's own, where no access of the
  module's code looks for them, so what the module reads and writes
  there by JDBC was missing. A table that the application's own schema
  files create too is one dataset, with the schema files of both.
- A JAR that an application holds without Maven coordinates, as a Gradle
  build makes it, is taken as a module of that application
  (`SdmapSql.homes/2` goes by the content of the JAR too). The events,
  the start and the database of the application are those of the module
  then: a listener of the application hears what the module publishes,
  and the other way. Before, both were kept apart.
- An event that the code wraps into a `PayloadApplicationEvent` itself
  (`publishEvent(new PayloadApplicationEvent<>(this, order))`) is
  published as the class of its payload, as Spring delivers it; before,
  on a channel of `PayloadApplicationEvent`, which the listeners of the
  payload class do not hear.
- A listener of every event hears the events that are plain objects.
  Spring wraps an event that is no `ApplicationEvent` into a
  `PayloadApplicationEvent` and so hands it to a listener of
  `ApplicationEvent` (`ApplicationListener<ApplicationEvent>`, the raw
  `ApplicationListener`, `@EventListener` with an `ApplicationEvent`
  parameter) and to one of `PayloadApplicationEvent<?>`. Such a listener
  now `listens` on the channels of these events too, in its source and
  across the sources of an application; before, their channel had no
  listener, without a warning. An `@EventListener` with an `Object`
  parameter `listens` on every channel as well; before, only on those of
  classes directly below `Object`. What the listener does then stands
  behind every event, also what it does only after an `instanceof`. A
  listener whose parameter is a type parameter that no class below binds
  (`E`, `PayloadApplicationEvent<E>`) stays as it was: Spring hands it
  what its bean is declared for.
- A listener of a lifecycle event of Spring Data JDBC that names its
  aggregate (`AfterSaveEvent<Order>`) listens on the channel of the
  event with the aggregate, no longer on that of the event class alone.
- The `resource_file`s of an artifact come from the `jar` analyzer; the
  analyzer no longer records them, and each `template` `represents` the
  `resource_file` of its file. Templates are thereby an abstraction (layer
  `templates`): a view without it, such as `code`, shows them as the
  files they are.

### Added

- A bean that is injected into itself (`@Lazy Service self`) has an `injects`
  link to its own class, so that calls on it are known to pass its proxy.
- `@Around` advice says where it calls `proceed()` (step `proceed`), also in
  a lambda or a method that it hands the join point to.

- The URL of an HTTP client, the statement of a JDBC, JPA or Neo4j call and
  the location of a resource or an inbound file adapter of a branch (`eu ? a : b`),
  a lambda, a method's result, a field, a collection or a call through an
  interface or an inherited method is found as well, not only one that is
  given as a constant or by the callers.
- A `listens` link of a Spring event names the `beans` that its listener
  method runs on, where components below the class of the method inherit
  it: Spring calls the method once on each of them. Readers then count
  what the method calls on `this` as sure for each bean (`sdmap query
  impact` shows it without `(possible)`).
- An event that a method reads from a field of its class
  (`publishEvent(pending)`) has the classes of the map that the methods
  of the class create and store there, as a heuristic; before, the call
  was unresolved where the declared type of the field said nothing.
- A method reference to a publishing method that is kept in a field
  (`this.emit = events::publishEvent`) publishes what the calls on that
  field pass (`emit.accept(new OrderPlaced())`), as a heuristic, at the
  line of each call; before, the reference was unresolved.
- Three more ways to the class of a published event. A string constant
  (`publishEvent("done")`) is published as `java.lang.String`. An event
  from a method without code (abstract, or of an interface) has the
  classes that the methods which implement it in the classes below
  create and return, each with `heuristic: true` where they differ. An
  event that is the result of a call which is given one class object
  (`publishEvent(mapper.map(source, OrderPlaced.class))`) is published
  with `heuristic: true` as the class of the map with that name, where
  neither the code nor the declared type of the argument names a class.
  Before, each of them gave the warning `unresolved_event_type` and no
  `publishes` link.
- Listeners whose event class only a `@Bean` method names. A listener
  class with a type parameter (`Adapter<E>` that implements
  `ApplicationListener<E>` or `ApplicationListener<PayloadApplicationEvent<E>>`)
  listens to the class that a `@Bean` method declares it for: by the
  return type `Adapter<OrderPlaced>`, or by the return type
  `ApplicationListener<OrderPlaced>` where the method creates the
  adapter. A class below that binds the parameter of a
  `PayloadApplicationEvent<E>` counts as well. Before, such an event had
  no listener in the map, without a warning.
- Listeners that the code registers as a lambda or a method reference.
  A lambda or a method reference handed to `addApplicationListener` of
  an application context or of an `ApplicationEventMulticaster`
  (`context.addApplicationListener(event -> ...)`,
  `multicaster.addApplicationListener(this::on)`) makes the method
  behind it a listener of the class of its last parameter; a `@Bean`
  method that returns `ApplicationListener.forPayload(...)` of a lambda
  or a method reference makes it a listener of the payload class of its
  return type. Their events had no listener in the map, without a
  warning.
- The lifecycle of Spring Data JDBC. Saving, deleting and reading an
  aggregate through a repository publishes events and calls entity
  callbacks; the map had the listeners on a channel that nothing
  published on, and the callbacks not at all. The methods of a Spring
  Data JDBC repository now publish the events of their aggregate:
  `save…` publishes `BeforeConvertEvent`, `BeforeSaveEvent` and
  `AfterSaveEvent`; `delete`, `deleteById`, `deleteAll(…)` and
  `deleteAllById` publish `BeforeDeleteEvent` and `AfterDeleteEvent`; a
  method that reads aggregates publishes `AfterConvertEvent`. The channel
  is that of the event class with the aggregate
  (`AfterSaveEvent<Order>`), since Spring hands such an event only to the
  listeners of its aggregate. Listeners are `@EventListener` methods and
  `ApplicationListener`s of such an event, and `onAfterSave` and its
  siblings directly below `AbstractRelationalEventListener<Order>`; a
  listener that names no aggregate (`AfterSaveEvent<?>`), or a class
  above the events, hears those of every aggregate. The method of an
  entity callback (`AfterSaveCallback<Order>`) listens on the channel of
  the event of the same name; a callback of deleting has
  `heuristic: true`, because Spring does not call it for `deleteById`.
  The events are published only where a listener of the artifact hears
  them, so an application without such listeners is unchanged.
- A listener of a library's class hears the published classes of the
  library below it. An application that publishes
  `ContextStartedEvent` and listens to `ApplicationContextEvent` had a
  channel without a listener, because the map does not hold the classes
  of libraries. Where a published class, or the class above it, is
  outside the map and a listener takes a type outside the map, the
  super class and the interfaces are now read from the class files in
  the libraries that the archive bundles (`BOOT-INF/lib`, `WEB-INF/lib`),
  level by level. The files are only parsed. The libraries are searched
  in the order of their names and the first one with the class counts;
  classes of the JDK are never looked up, and the number of classes read
  is bounded.
- Events that wait in a collection until they are published. An event
  that the code takes out of a collection (the element of a loop,
  `poll()`, `remove()`, `pop()`, `get(i)`) is read as an element of it.
  For a collection built in place or one that is a parameter, that is
  what `forEach` gets. For a collection in a field of the class (an
  outbox, the pending events of an aggregate of the application's own),
  the publishing method gets a `publishes` link with `heuristic: true` to
  each class that the methods of the class put into the field (`add`,
  `addAll`, `offer`, `push`), also what their callers pass; the same for
  a collection that a method of the map returns from its field, also as
  a copy (`new ArrayList<>(events)`) or an unmodifiable view. The links
  are a heuristic because what an instance holds depends on what was
  called on it before: two callers that share an outbox both get the
  events of both. Before, these calls were unresolved.
- `publishEvent` as a method reference and in a lambda. A method
  reference to a publishing method (`events::publishEvent`) was not read
  as a publication at all; it now publishes each element of what
  `forEach` or `ifPresent` is called on with it. A lambda that publishes
  its parameter (`all.forEach(e -> events.publishEvent(e))`) and a method
  reference to a method of the application that does so
  (`all.forEach(this::publish)`) get the same. The elements are those of
  a collection built in place (`List.of`, `Set.of`, `Arrays.asList`,
  `Stream.of`, `Optional.of`, an array filled at once), or, for a
  collection that is a parameter, what the callers pass. A value that a
  lambda captures (`() -> events.publishEvent(event)`) is followed like a
  parameter. Where the class stays open, such as at the end of a chain of
  stream operators, the build warns with `unresolved_event_type`; a
  method reference was silent before.
- More of what a Spring event listener returns is published. Where the
  declared return type says nothing (`Object`, `Object[]`, `List<Object>`),
  the listener publishes the classes of the objects that its code creates
  and returns, also as the elements of an array or of a collection built
  in place (`List.of(…)`, `Set.of(…)`, `Arrays.asList(…)`), with
  `heuristic: true` unless there is one such object. A listener that
  returns a `CompletableFuture`, a `CompletionStage`, a `Mono` or a `Flux`
  publishes the class the type yields. Before, these events had no
  publisher, and a returned future or reactive type got a channel of its
  own class, which nobody listens to; `Void` no longer gets one either.
- A publisher that publishes its parameter is followed five levels of
  callers up instead of three. Every caller of the publisher itself
  counts as before; above that, the numbers of callers of the levels,
  multiplied, may reach 2500 (before: 50 on each of two levels).
- The domain events of Spring Data are published where the aggregate is
  saved. The methods of a repository that the map has and that Spring
  Data publishes for (`save…`, `delete`, `deleteAll`, `deleteInBatch`,
  `deleteAllInBatch`, with one parameter) get a `publishes` link to the
  channel of each event class that the aggregate class, or a class above
  it, hands to `registerEvent` or `andEvent` of `AbstractAggregateRoot`,
  and of the return or element type of its method with `@DomainEvents`.
  The links carry `heuristic: true`, as the events an instance holds
  depend on what was called on it before. Before, such an event had no
  publisher in the map, so the effects of its listeners were missing
  behind every call of `save`.
- `shape` on tables, `short_name` and `shown_in` on gRPC operations, `shown_in`
  on served HTTP operations and `stereotypes` on system properties, for
  viewers.
- Two more forms of Spring event listeners are found. A `@Bean` method
  that returns its `ApplicationListener<X>` as a lambda or a method
  reference (`return event -> ...` or `return handler::handle`) makes the
  body of the lambda or the referenced method the listener of `X`. And an
  annotation of the application's own that is composed of
  `@EventListener` (or `@TransactionalEventListener`,
  `@ApplicationModuleListener`) hands on the event classes of an
  attribute with `@AliasFor` to `classes` or `value` of that annotation
  (`@OnEvent(OrderPlaced.class)`). Before, both had no `listens` link, so
  the event had no listener in the map, without a warning.
- Spring events cross the border between a module and the application
  that bundles it. The channel of an event class is an element of the
  application, in its namespace, as tables and the start of the
  application are; a module that several applications bundle has one in
  each. Before, each `jar` source had its own channel for the same event
  class, so an event that a module published did not reach the listeners
  of the application, and the other way. A listener also hears a subclass
  that another source of its application publishes, and as a heuristic a
  declared type above its event class. A method that passes its event to a
  publisher of another source publishes in its own applications only.
  **Changed keys:** in a map with several `jar` sources, the event
  channels of a module move to the application, and their keys carry its
  namespace. A map with one `jar` source stays the same.
- The class of a published event is found where the event comes from,
  from the `control_flow` of the `jar` analyzer. A method that publishes
  its parameter (a publisher of the application's own, such as an event
  bus) no longer publishes the declared type of that parameter: each
  method that calls it publishes the class of what it passes, at the line
  of its call, up to three levels up, also where the call names an
  interface, in another `jar` source, or hands over a lambda or a method
  reference for a `Supplier`. Before, such an event reached only the
  listeners of the declared type, or none with `Object`. The result of a
  method of the map (a factory) has the classes that method creates, and
  one of two values (`ok ? new A() : new B()`) has both classes with
  `heuristic: true`; before, it was the last one in the bytecode, as
  exact. Where only a declared type is known, the listeners of the
  classes below it listen on its channel with `heuristic: true`; before,
  they were missing without a warning. `multicastEvent` on an
  `ApplicationEventMulticaster` publishes like `publishEvent`. Without
  `control_flow`, and where it gives no class, the result is as before.
- Event listeners are found where the annotation is not on the method
  that runs. A method that overrides or implements a method with
  `@EventListener` (or `@TransactionalEventListener`,
  `@ApplicationModuleListener`) of a super class or an interface listens,
  as in Spring; before, the `listens` link was on the annotated method,
  and the effects of the bean's own method were missing. A listener
  whose parameter is a type parameter of its class (`Handler<T>` with
  `handle(T)`, also `ApplicationListener<E>` through a generic base
  class) listens to the classes that the concrete classes below bind it
  to; before, it listened to `Object` or `ApplicationEvent`, so it was
  missing at its own events and possible at many others. An abstract
  method, and the bridge method that the compiler adds below a generic
  method (it carries the annotations of the real one), no longer listen.
- The `@Node` classes of Spring Data Neo4j are entities (`stored_as`).
- Says that a `ResponseEntity` and an `HttpEntity` wrap one value, in the
  attribute `containers` of the artifact.
- Beans that Spring XML declares are found in every archive, not only in
  a WAR with `web.xml`: the analyzer reads the files that a class names
  with `@ImportResource` and the files these `<import>`, below the root
  of the archive's classpath. Their beans count in every `jar` source of
  the map: the class is a `component` with the stereotype `xml_bean`,
  gets its beans injected and arrives at the points of other classes,
  aspects and transactions run round it, and its methods handle the
  start of the application. Before, a class of a module that only XML
  declares was no bean, and a point of its type named none. A file in
  another archive than the class that names it is not read.
- Code that Spring Security calls when the application authenticates
  someone itself is linked (`SdmapSpring.Authentication`): a method that
  calls `authenticate` of an `AuthenticationManager`, an
  `AuthenticationProvider` or a `ProviderManager` `requests`
  `loadUserByUsername` of the `UserDetailsService` bean and
  `authenticate` of the `AuthenticationProvider` bean, through the
  `operation` that the bean's method exposes as API (technology `java`),
  with `heuristic: true` and the `lines` of these calls. Beans of one
  type with several such methods get no link, because the setup that
  picks one is not read. Before, the bean's method had no entry and the
  login named nothing it reads.
- The start of the application is an entry (`SdmapSpring.Startup`): a
  `trigger` of the new technology `startup`, one per application, that
  the methods of beans which Spring calls while the application starts
  `handle`: a method with `@PostConstruct`, `afterPropertiesSet()` of an
  `InitializingBean`, the `initMethod` of a `@Bean` method, `run` of a
  `CommandLineRunner` or an `ApplicationRunner`,
  `afterSingletonsInstantiated()` of a `SmartInitializingSingleton`, and
  a `@Bean` method that returns one of these interfaces (it builds the
  runner, mostly as a lambda). A module's beans handle the start of each
  application that bundles the module. Before, such code had no entry:
  `query impact` on it named nothing that sets it off, and no query led
  to what it does.
- What an application switches on holds for the modules it bundles: an
  `@Aspect`, `@Transactional`, a caching, retry, validation or method
  security annotation in a `jar` source without the switch is linked if
  an application of the map that bundles that source as a library has the
  switch (`@EnableAspectJAutoProxy`, `@EnableCaching` …, or Spring Boot's
  auto-configuration with the library it needs). Before, such a module
  got the warning `aspect_not_enabled` and no `intercepts` links.
- The bean of a Spring Data repository also `represents` the classes with
  the code of its fragments (`SdmapSpring.Fragments`), found by Spring
  Data's rule: the name of the fragment's interface or of the repository
  and the postfix `Impl`, or the one that
  `@EnableJpaRepositories(repositoryImplementationPostfix = …)` sets. A
  method of such a class that replaces a method of another interface of
  the repository `implements` it, `via` the repository. A call on the
  repository now leads into that code: the web map opens it instead of
  ending with "no code in the map", and `query impact` names its effects
  for sure and the entries that set off a fragment's method.
- The classes and beans of all `jar` sources of a map count for each of
  them: an `injects` link leads to a class of another source, its `points`
  name the beans of any source that arrive there, and super types and
  annotation classes are found in another source too. Before, a class that
  got a bean of another module injected had no link to it.
- `reads`, `writes` and `requests` links to tables, graph data and
  routines carry `lines` where the access is made at a call in the code:
  `JdbcTemplate`, `NamedParameterJdbcTemplate`, `JdbcClient`,
  `SimpleJdbcCall`, `EntityManager`, Hibernate's `Session` and
  `HibernateTemplate`, `JdbcAggregateTemplate`, `Neo4jTemplate`,
  `Neo4jClient`, a repository method that the repository inherits, and a
  generic DAO's method called for an entity. Queries then list the access
  where the code makes it. A repository method's own query has none.

- `injects` links carry `points`: for each field that holds injected
  beans and each `@Lookup` method, the classes of the beans that arrive
  there. The beans are the classes with a stereotype, XML beans, and
  what `@Bean` methods and `FactoryBean`s return according to their
  code (a class, or a lambda); Spring's choice among several of a type
  is followed (`@Qualifier`, `@Named`, `@Resource`, `@Primary`, the name
  of the field or parameter, type arguments; all of them for a
  collection, map, array or `ObjectProvider`). Fields of super classes
  count, and so do annotated fields and setters of classes without a
  stereotype, which now have `injects` links too.

- `intercepts` links from the bean methods that `@PreAuthorize`,
  `@PostAuthorize`, `@PreFilter` and `@PostFilter` call, such as
  `@guard.mayRead(#id)`, to what the rule guards; warning
  `rule_bean_not_found` where the bean or its method is not found. The
  interceptor of these rules has Spring Security's `order` unless its
  switch names one.
- The analyzer reports its progress over the sources through `progress`
  in its input, and over the analyses of each source's artifact, one step
  each, through `nested`, for the progress bars of `sdmap run`; its result
  does not depend on it.

- Spring Data JDBC (`SdmapSpring.Jdbc`): the tables that aggregates are
  stored in, and what repositories and `JdbcAggregateTemplate` read and
  write: an aggregate as a whole, with the tables of its parts. Its
  repositories no longer give the warning `unsupported_data_store`; those
  of R2DBC still do.

- Spring Data Neo4j (`SdmapSpring.Neo4j`): the labels, relationship types
  and procedures of the graph database (technology `neo4j`), the classes
  that map to them, and what repositories, `Neo4jTemplate` and
  `Neo4jClient` read, write and call. Its repositories no longer give the
  warning `unsupported_data_store`; a query that cannot be read gives
  `unresolved_cypher`.

- Served `http` operations record their path variables with the types
  of the handlers' `@PathVariable` parameters (`http.variables`).
- `EntityManager` named queries are also found among the named queries
  of the artifact (`jpa.named_queries`), as the `jpa` analyzer gives them
  for `orm.xml` queries outside the entities.
- RabbitMQ sends: `convertAndSend` and `send` on a `RabbitTemplate`
  (`RabbitOperations`, `AmqpTemplate`) through the default exchange
  publish to the queue that the routing key names: exactly with the
  exchange `""`, by a heuristic with the routing key alone or
  `spring.rabbitmq.template.routing-key`. Sends to other exchanges are
  not read. A `template` in the setup of AMQP for each `@Bean`
  `RabbitTemplate`, whose `setBeforePublishPostProcessors` and
  `addBeforePublishPostProcessors` run `before` each send; the sends
  name it in `clients`, read from the field they are called on.

- RabbitMQ setup: a `listener_factory` in the setup of AMQP for each
  `@Bean` `SimpleRabbitListenerContainerFactory`, whose
  `setAfterReceivePostProcessors` intercept `before` each
  `@RabbitListener` method that the factory runs (`containerFactory`,
  else `rabbitListenerContainerFactory`).

- gRPC channel and stub beans (`SdmapSpring.GrpcBeans`): a `@Bean` method
  that returns a `ManagedChannel` or `Channel` is a channel of the setup
  (`spring channel <bean>`) with the target it passes to the channel
  builder (a constant, a `@Value` field or parameter, a
  `@ConfigurationProperties` property). A stub call in a bean that gets
  the channel bean injected and builds its stub on it, or that gets a
  stub bean built on it, `requests` the gRPC method in the namespace of
  the target, per profile, `heuristic: true`, with `lines` and `clients`.
  Spring's injection is read by `@Qualifier`, else name, else the only
  bean of the type; with several and no hint, and for a target the code
  reads from the environment, there is no link.

- Querydsl: `selectFrom` and `from` read, `update`, `delete` and
  `insert` write the tables of the entity whose query class's static
  field the statement names (`QOrder.order` for `Order`), on
  `JPAQueryFactory`, `JPAQuery` and Hibernate's Querydsl classes.

- Spring Data REST (`SdmapSpring.DataRest`): with Spring Data REST bundled
  or `@RepositoryRestResource` on a class, each exported repository
  serves HTTP operations under its path (`@RepositoryRestResource(path)`,
  else the entity's name in the plural) below
  `spring.data.rest.base-path`: `GET`/`POST` on its path and
  `GET`/`PUT`/`PATCH`/`DELETE` on `{path}/{id}` for CRUD repositories,
  exposed by the repository, and `GET {path}/search/{name}` for each query
  method (`@RestResource(path)`), exposed by the method. `exported =
  false` hides a repository or a method; the operations record where the
  base path came from.

- `lines` on `requests` links of Spring gRPC clients: the source lines of
  the stub calls that `grpc_java` recorded.

- Kafka setup: a `template` in the setup of Kafka for each `@Bean`
  method that returns a `KafkaTemplate` (or Boot's `kafkaTemplate`, if it
  has interceptors), with its `ProducerInterceptor`s
  (`setProducerInterceptor`, then those of its producer factory: put
  under `interceptor.classes` into the configuration map of a factory
  built in the code, or else
  `spring.kafka.producer.properties.interceptor.classes` for Boot's,
  `binding: global`), running `before` each send; each Kafka
  `publishes` link names the template it is made on (`clients`), read
  from the field it is called on. A `listener_factory` for each `@Bean`
  `ConcurrentKafkaListenerContainerFactory` (and Boot's
  `kafkaListenerContainerFactory` with the only `RecordInterceptor`
  component), whose `setRecordInterceptor` and `setBatchInterceptor`
  intercept `before` each listener that the factory runs
  (`containerFactory`, else the default name).

- HTTP clients: a `client` in the setup of HTTP for each `@Bean` method
  that returns a `RestTemplate`, `RestClient` or `WebClient`, and an
  `interceptor` for each class it registers
  (`RestTemplateBuilder.additionalInterceptors` and `interceptors`,
  `RestTemplate.setInterceptors` and `getInterceptors().add`,
  `RestClient.Builder.requestInterceptor`, `WebClient.Builder.filter`),
  linked with `intercepts` in the order registered; a client built with
  the `RestTemplateBuilder` bean then runs what the
  `RestTemplateCustomizer` beans add (`binding: global`). Each request names
  the client bean it is made on (`clients`), read from the field it is
  called on: by `@Qualifier`, by name, or as the only client of its type.
- OpenFeign clients: a `client` in the setup of HTTP for each
  `@FeignClient` interface (named by its service), whose requests name it
  in `clients`. Its `RequestInterceptor` beans intercept it `before` each
  request: component classes and `@Bean` methods outside any client's
  `configuration` on every Feign client (`binding: global`), those of its
  `configuration` classes only on it (`binding: registration`).
- Feign request interceptors from configuration properties
  (`spring.cloud.openfeign.client.config.<name>.request-interceptors`,
  as a comma-separated list or indexed): those of `default` on every
  Feign client (`binding: global`), those of a client's name on it
  (`binding: registration`), after its beans, as Feign adds them.
- An interceptor registered as a lambda is resolved: its link starts at
  the method that writes it.
  An interceptor whose class the code does not show, such as a lambda, is
  a warning (`interceptor_not_resolved`).
- Generic DAOs and services resolve deeper (`SdmapSpring.Daos`): a method
  of the generic class that calls one of its own open methods (`update(e)`
  calls `save(e)`) reads and writes as that one does; a subclass that
  calls the generic method itself (`super.save(e)`) binds it to its own
  entity; and a call through a field of a generic type
  (`GenericDao<Owner> dao`, or an interface that the generic class
  implements) takes the entity from the field's type arguments. All as a
  heuristic.

- An access that persists, updates or removes entities also writes the
  tables of the entities that JPA cascades it to (`cascade` `PERSIST`,
  `MERGE`, `REMOVE`, `ALL`, `orphanRemoval`), transitively, with
  `lifecycle` of the events cascaded to them, so that their callbacks
  run there (`SdmapSpring.Cascades`). Loading does not cascade.

- A `reads` link of a table that a JPQL query names itself and also
  reaches through joins (such as `select r from Tag t join t.products p
  join p.tags r`) has `named: true` next to `via`, so the direct read is
  no longer hidden by the joins.

- A repository method with `@Query` or a named query that selects
  entities, not `@Modifying`, reads with `lifecycle` `load` for the
  entities its return type names (the repository's entity if it names
  none but may hold one), so that `@PostLoad` callbacks run there. A
  count or a projection loads none.

- `reads` and `writes` links of accesses that go through the life of an
  entity's objects (Spring Data `save…`, `delete…` and finders that
  return entities; `EntityManager` and Hibernate `Session` `persist`,
  `merge`, `remove`, `find` …) carry `lifecycle`: the concrete entities
  and the events (`persist`, `update`, `remove`, `load`), so that readers
  run their JPA callbacks. Queries, batch deletes, JDBC and
  `StatelessSession` carry none (`SdmapSpring.Lifecycle`).
- Model attributes and views of handler methods of view controllers
  (`SdmapSpring.Views`), as the members `model` and `views` of the `spring`
  attribute: the attributes of the model with their types (from
  `@ModelAttribute` methods and parameters, parameters bound without the
  annotation, `addAttribute`/`put` on a `Model`, `ModelMap` or `Map`
  parameter, `ModelAndView.addObject` and flash attributes), and per path
  the returned view name, `redirect:` or `forward:` target (also of a
  `ModelAndView` or `RedirectView`), with a heuristic `outcome` `ok` or
  `error` and the `condition` that tells an error (`hasErrors()`,
  `rejectValue(…)`, an exception handler). Helpers of the same class are
  followed. The golden file of the sample app has the `views` of its
  controller method.
- Spring AOP as cross-cutting behaviour (`SdmapSpring.Aop`): `intercepts`
  links from the advice methods of `@Aspect` beans to the methods, classes
  or packages their AspectJ pointcut selects, matched with the new
  library `sdmap_aspectj`; a package link carries
  `scope: {represented_by: {framework: spring}}` and stands for the
  package's Spring components; package and class links name the methods
  the proxy reaches in `scope.methods`. AOP is on with `@EnableAspectJAutoProxy`,
  `<aop:aspectj-autoproxy>` or Spring Boot with `aspectjweaver`.
  Run-time designators give heuristic links. Warnings
  `unresolved_pointcut` (for example `cflow`), `aspect_not_enabled` and
  `aspect_not_supported` (XML `<aop:config>`, advisor beans).

- Spring Security's URL rules as cross-cutting behaviour
  (`SdmapSpring.SecurityRules`): `intercepts` links from the interceptor
  `aspect spring security` to each HTTP endpoint, with the rule that
  guards it (`access`, `roles`, `authorities`, `rule`, `method`, `chain`)
  as Spring picks it: the first filter chain by `@Order` and its first
  matching rule; rules that may apply instead are listed in
  `candidates`. Read from `SecurityFilterChain` beans (lambda DSL and
  chained calls), `WebSecurityConfigurerAdapter` (Spring Security 5) and
  `SecurityWebFilterChain` beans in reactive applications; paths of
  `web.ignoring()` get no link, and Spring Boot's default chain guards
  every endpoint (`default: true`) when the application defines none.
  Warning `unresolved_pattern` for computed request matchers.
- Spring Web as cross-cutting behaviour (`SdmapSpring.WebAspects`):
  `intercepts` links with `mechanism: pipeline` from servlet filters
  (filter beans, `FilterRegistrationBean`, `@WebFilter`, `web.xml`),
  handler interceptors (`addInterceptors` with `addPathPatterns`,
  `excludePathPatterns` and `order`) and WebFlux `WebFilter`s to the HTTP
  endpoints their patterns match, and from the `@ExceptionHandler`
  methods of controller advice and of controllers (`error_handling`) and
  body advice to the controllers in their scope. Warnings
  `unresolved_interceptor` and `unresolved_pattern` where the code
  computes what it registers, and `aspect_not_enabled` for a `WebFilter`
  outside a reactive application.

- Declarative transactions as cross-cutting behaviour (`SdmapSpring.Aspects`):
  `intercepts` links from the interceptor `aspect spring transaction` to
  the beans' classes or methods that Spring's `@Transactional`, Jakarta's
  or `javax`'s `Transactional` make transactional, also through composed
  annotations, interfaces and super classes, and only where the proxy
  reaches (class proxy, JDK proxy or AspectJ weaving), with the settings
  of the annotation; the inherited methods of Spring Data JPA
  repositories are transactional without annotation (`implicit`). Warning
  `aspect_not_enabled` where transactions are not switched on.
- More declarative cross-cutting behaviour in `SdmapSpring.Aspects`, each
  with its own interceptor `aspect spring <concern>`: `@Async` (`async`),
  Spring's and JSR-107's caching annotations with `@CacheConfig`
  (`caching`), Spring Retry's `@Retryable` with `@Recover` and Spring 7's
  `@Retryable` (`retry`), Spring 7's `@ConcurrencyLimit` (`rate_limit`),
  Spring Security's pre/post annotations, `@Secured` and JSR-250's
  `@RolesAllowed`, `@PermitAll` and `@DenyAll` (`security`, by
  `@EnableMethodSecurity`'s flags), and `@Validated` classes' methods with
  constraints (`validation`, switched on by Spring Boot with Hibernate
  Validator or a `MethodValidationPostProcessor` bean). Each needs its
  switch (`@EnableAsync`, `@EnableCaching`, `@EnableRetry`,
  `@EnableResilientMethods`, `@EnableMethodSecurity`), else the warning
  `aspect_not_enabled` names the annotation and the missing switch.

### Changed

- The expressions of open projections (`@Value("#{target.…}")`) are parsed
  with `sdmap_spel`: safe navigation (`target.customer?.name`), getters
  within a path and expressions within text (`Order #{target.number}`) are
  read, a call on the value ends the path (`target.number.substring(0, 3)`
  reads `number`), and `target.x` in a string literal is no longer read.
- Parameters that Spring binds as model attributes without
  `@ModelAttribute` are recognized by Spring's own rules: `@Validated` and
  other annotations that bind nothing no longer hide them, nor does an
  array of a class; enums, other simple types of the application, lists of
  uploaded files and parameters with a binding annotation as a
  meta-annotation (such as an own `@CurrentUser`) no longer count. They
  are `heuristic` only if their type is not in the map or the application
  has an argument resolver of its own.
- The analyzer reads each class of an artifact once, finds archive
  entries by name, and works on data access, HTTP clients and gRPC beside
  its other steps; its result does not change.
- Renamed the Mix application `sdm_spring` to `sdmap_spring` and its modules from
  `SdmSpring` to `SdmapSpring`.

- `injects` links of a parameter or field that is a collection, map,
  `Optional` or provider of beans (`List<Strategy>`,
  `Map<String, Strategy>`, `ObjectProvider<Strategy>`) lead to the class
  of its element type instead of the container.

- The XML reader moved to the shared library `sdmap_xml` (`SdmapXml`, before
  `SdmapSpring.Xml`), which `sdmap_jpa` uses as well; it reads as before.
- gRPC interceptors are linked from their own `interceptCall` method
  where the class declares it (else from the interceptor as before), with
  `mechanism: pipeline`, `phase: around` and `binding`, so chains follow
  the interceptor's code.
- `intercepts` links carry the `stage` where they run: `transport` for
  servlet filters, WebFlux filters, Spring Security's URL rules and gRPC
  interceptors, `dispatch` for handler interceptors, `invocation` for
  declarative behaviour and Spring AOP, `handling` for controller advice.
- A link of declarative cross-cutting behaviour (such as `@Transactional`)
  to a class carries `scope.methods` with the methods its proxy reaches,
  so that readers no longer count constructors and `private`, `static`,
  `abstract` or `final` methods as intercepted.
- The interceptor `aspect spring security` is named `Security` (was
  `Method security`), since it now carries the URL rules as well.
- A JDK proxy of a class without an interface is a class proxy, as in
  Spring, and `proxyTargetClass` on any switch of Spring's shared
  auto-proxy creator (transactions, caching, Spring Retry, method
  security) makes all of them use class proxies.
- Generic DAOs and services (`SdmapSpring.Daos`): a method that calls a
  method of a generic class, such as `GenericDao<T>` or
  `EntityService<K, E>`, whose entity the class does not know (the
  EntityManager with a `Class<T>` field, `persist` of a `T`, or a Spring
  Data interface field), reads and writes the tables of the entity that
  the receiver's subclass binds, also through an interface the subclass
  implements (heuristic).
- Repository fragments: a call of a method that a fragment of the
  repository declares (`OwnerRepositoryCustom`, implemented by
  `OwnerRepositoryImpl`) is no longer read or written by its name; the
  fragment's code reads and writes.
- Database access through JPA's `EntityManager`, Hibernate's `Session`
  and `StatelessSession`, and Spring's `HibernateTemplate`
  (`SdmapSpring.EntityManager`): query constants (JPQL, HQL, native SQL),
  named queries and named stored procedures (from the entities'
  `jpa.named_queries`), stored procedures by name, the entity of `find`,
  `getReference`, `get`, `load` and Criteria queries by its class constant,
  and the entity of `persist`, `merge`, `remove`, `save`, `delete` … by the
  type of the object (heuristic unless it is created right there).
- Spring Data repositories that extend Spring Data through base
  interfaces of their own (`BaseRepository<T, ID>`) bind the entity there,
  by the bases' `type_parameters` (up to five levels). Interfaces with
  `@NoRepositoryBean`, and bases whose entity is a type variable, are no
  repositories and no beans.
- Warnings `unsupported_data_store` for repositories of stores other than
  JPA (MongoDB, Elasticsearch, Cassandra, Neo4j, Redis, R2DBC, Spring Data
  JDBC …), which get no `reads` or `writes`, and `unresolved_entity` for a
  JPA repository whose entity maps to no table.
- Spring Data in modules: repositories find their entity's tables through
  the `maps` links of entities in other artifacts, and a module bundled by
  an application reads and writes the application's tables and routines
  (`SdmapSql.homes/2`). A `JOINED` subclass's repository reads and writes
  each of its tables.
- Projections (`SdmapSpring.Projections`): an interface of the artifact
  that a repository method returns instead of its entity
  (`List<OrderSummary>`, `Optional<…>`, `Page<…>`, `Flux<…>` …) gets a
  `derives` link to the entity, with each property of its getters and
  the path of entity fields it reads (`customerName` → `customer.name`).
  The link is marked `heuristic`, since the pairing is by name. Also:
  DTO classes and records by the parameter names of their constructor;
  JPQL constructor expressions (`select new x.Dto(o.number, c.name) …`)
  by position, in `@Query` and in queries the code runs through the
  `EntityManager` or a Hibernate `Session`; query aliases matched to an
  interface's getters (native SQL: through the columns the entity maps);
  open projections (`@Value("#{target.a + target.b}")`) by the paths in
  their expression, which is recorded, not evaluated; and the class
  constant passed to a dynamic projection (`findByStatus(s,
  OrderSummary.class)`). Inherited fields of entities count.
- Derived query methods read the tables that the associations of their
  properties reach (`findByCustomerName`, `findByItems_Sku`, also in
  `OrderBy`; `SdmapSpring.DerivedQueries`); joins of sub-queries are
  followed; tables reached through joins carry the attribute `via`
  (root entity and path of fields). `@Query` with `#{#entityName}`, and
  named queries `Entity.method` (`@NamedQuery`, `@NamedNativeQuery`,
  `META-INF/jpa-named-queries.properties`) for repository methods without
  `@Query`. A getter of a projection interface that returns another
  projection interface for an association makes that one derive from the
  association's entity.
- Queries that the code assembles (string concatenation,
  `StringBuilder`, `String.format`) for the `EntityManager`, Hibernate's
  `Session`, `HibernateTemplate`, `JdbcTemplate`,
  `NamedParameterJdbcTemplate` and `JdbcClient` read and write the tables
  they name (heuristic), with parameters followed into the callers that
  pass them; an unknown part is no table.
- JPQL and HQL joins of associations (`join o.customer c`, `join fetch
  o.lines`) read the target entity's tables and the join or collection
  table of the field (`SdmapSpring.Joins`). Joins and projections find
  entity classes and their fields in any artifact of the map, such as a
  module of entities that the artifact depends on.
- A custom base class of Spring Data JPA repositories
  (`@EnableJpaRepositories(repositoryBaseClass = …)`, in the annotation's
  base packages, else its class's package): a call of one of its methods
  on a repository reads or writes the repository entity's tables by what
  the method does in its code (`SdmapSpring.RepositoryBase`, heuristic).
- Files arriving as triggers (`SdmapSpring.FileTriggers`): each folder that
  a Spring Integration file inbound adapter polls (Java DSL
  `Files.inboundAdapter` with `patternFilter`, `FileReadingMessageSource`
  with `setDirectory` and `SimplePatternFileListFilter`, XML
  `int-file:inbound-channel-adapter`) is a `trigger` of the technology
  `file`, with its file name patterns. The code it starts `handles` it
  (`heuristic: true`): the `@ServiceActivator`, `@Transformer`,
  `@Splitter`, `@Router` or `@Filter` methods of its channel, and in the
  Java DSL the lambdas and method references of the flow.

- Spring's `Resource` (`SdmapSpring.Resources`): methods that read a
  resource (`getInputStream`, `getContentAsString`,
  `getContentAsByteArray`, `readableChannel`), write one
  (`getOutputStream`, `writableChannel`) or read a pattern
  (`getResources`). The location comes from `new ClassPathResource`,
  `new FileSystemResource`, `ResourceLoader.getResource`, a `@Value`
  field, a `@ConfigurationProperties` getter or the callers. `classpath:`
  (also without a prefix) links with `reads_resource` to the matching
  `resource_file` elements; `file:` gives a `dataset` of the technology
  `file` with `reads` or `writes` (`heuristic: true`, `lines`). A
  resource whose location is not known is left out without a warning.
- HTTP clients: a field or getter of a `@ConfigurationProperties` class
  in a URL stands for its key (`SdmapSpring.CodeValues`, shared with
  `SdmapSpring.Resources`).

- HTTP clients: a URL that the code assembles keeps its constant parts
  (concatenation, `StringBuilder`, `String.format`, `UriComponentsBuilder`);
  what it computes at run time becomes `{}`, a field stands for its
  `@Value` expression, and a URL passed in as a parameter is looked up in
  the callers (from the `jar` analyzer's `calls` links). A URL without any
  constant part gives the warning `unresolved_url`.

- Spring event listeners that decide in code which events they take
  (`SmartApplicationListener`, `GenericApplicationListener`): their
  `onApplicationEvent` listens to each class that `supportsEventType` names
  as `X.class`, with `heuristic: true`; where it names none, the warning
  `unresolved_event_type`.

- Spring application events with generic types: a listener that returns
  a `Collection`, `List` or `Set` of events publishes their element class,
  and a listener of `PayloadApplicationEvent<X>` listens to `X` (from the
  `jar` analyzer's `generic_returns` and `generic_parameters`).

- Spring application events: a `channel` (technology `spring_event`) per
  event class in the namespace of the application, with `publishes` links
  from calls of `publishEvent` (exact for `new Event(...)`, a heuristic for
  declared types) and from listeners that return an event, and `listens`
  links from `@EventListener`, `@TransactionalEventListener`, Spring
  Modulith's `@ApplicationModuleListener` and `ApplicationListener`, with
  `synchronous`, `phase` and `condition`. A listener also listens on the
  channels of published subclasses of its event class. The control flow
  now goes on from the publisher to its listeners. Warning
  `unresolved_event_type` for a `publishEvent` whose event class is not
  known.

- Each gRPC operation that the analyzer creates for Spring gRPC `carries`
  its request and response message, as the `grpc_java` analyzer recorded
  them.
- Interceptors that Spring gRPC applies: an `interceptor` in the setup of
  gRPC for each class or `@Bean` method annotated `@GlobalServerInterceptor`
  or `@GlobalClientInterceptor` (linked with `intercepts`, `global: true`,
  to every Spring gRPC service or channel) and for each class that
  `@GrpcService(interceptors = …)` names (linked to that service), with
  the `order` of its `@Order`.
- A gRPC service `component` (`framework: "grpc"`, stereotype
  `grpc_service`) for each class with methods that Spring gRPC registers; it represents
  the class's bean (or the class), so the gRPC level shows one box per
  service.
- Spring gRPC: a channel named by its address
  (`createChannel("dns:///greeter:443")`) is the target itself; it was
  read as a placeholder's key and gave the namespace `///greeter`.
- The setup of gRPC that Spring gRPC builds: its `server` with the port of
  `spring.grpc.server.port` and a `channel` for each channel name, with
  its configured target and namespace.
- Spring gRPC (`SdmapSpring.Grpc`): `@GrpcService` classes and other beans
  that implement a gRPC service `expose` its methods (`operation`,
  technology `grpc`) in the namespace of `spring.application.name`;
  calls of stubs that `@ImportGrpcClients` imports, or that a class
  builds on a channel from `GrpcChannelFactory.createChannel` (heuristic),
  `request` them in the namespace of the channel's configured target,
  per profile. The analyzer runs after `grpc_java` and builds on its
  enrichments; a method that `grpc_java` already linked gets no second
  link, and services of grpc-spring and LogNet are left to their own
  analyzers. `@GrpcService` counts as `@Service`.
- grpc-spring's `@GrpcService` (`net.devh`) and LogNet's `@GRpcService`
  count as `@Service`, so their services are beans; their gRPC links come
  from the `grpc_spring` and `lognet_grpc` analyzers.

### Changed

- An inherited repository method that the code calls (`save`, `findById`
  …) is now a method of the repository in the map (see the `jar`
  analyzer): it reads or writes the entity's table itself, and the calling
  method reaches it by its `calls` link, instead of reading or writing the
  table directly.

- Spring Data and Spring JDBC (`SdmapSpring.Data`): repository methods
  (derived queries, `@Query`, `@Modifying`), calls of inherited repository
  methods, and SQL constants of `JdbcTemplate` (heuristic) `read` and
  `write` tables; `@Procedure` and `SimpleJdbcCall` `request` stored
  routines (`operation`, technology `sql`).
- The analyzer runs after `flyway` and `jpa`: a table that they found is
  not created again from `schema.sql`, but gets the
  attribute `spring` with its `schema_files`. The SQL reader moved to the
  library `sdmap_sql` (`libs/sql`).
- The readers of configuration files and values (`SdmapSpring.Config`,
  `SdmapSpring.ConfigValues`, `SdmapSpring.Yaml`) moved to the library
  `sdmap_spring_config` (`libs/spring_config`) as `SdmapSpringConfig`,
  `SdmapSpringConfig.Values` and `SdmapSpringConfig.Yaml`, so that other
  plugins can read Spring configuration.
- Tables (`dataset`, technology `sql`) are in the namespace of the
  application, its Maven `group:artifact`, instead of `null`; their ids
  change.

- Contracts follow the specification's interaction concepts: endpoints
  and the endpoints that Feign clients request are `operation` elements
  (technology `http`, attribute `http`), listened channels are `channel`
  elements (technology `kafka`, `amqp` or `jms`), tables are `dataset`
  elements (technology `sql`, one per table across schema files), and
  schedules are `trigger` elements (technology `schedule`) with `handles`
  links from their methods. Each carries the attribute `contract` with its
  canonical address, so `/api/owners` and `/api/owners/` are one operation.

### Fixed

- The target of a gRPC channel bean is found if a method returns it.
- The topic of a Kafka send and the queue of a RabbitMQ send are followed
  through helpers, branches, lambdas, results, fields, collections and
  interfaces, and belong to the method that decides them. A send whose
  topic was not known showed its message as the topic, and a RabbitMQ send
  was left out in silence; both now give the warning `unresolved_channel`.
- Projections of a repository method derive from the entity also with the
  queries `from Order o` (without `select`) and `select o as o …`, and with
  native SQL without aliases, by the names of the columns (`select *`,
  `select o.number, o.customer_id`); a JPQL query that selects several
  entities without aliases gives no projection.
- The pointcut `bean(…)` knows the name that `@Service`, `@Repository`,
  `@Controller`, `@RestController` or `@Configuration` gives a bean.
- Loading objects through JPA also reads the tables of the associations
  loaded with them (`EAGER`, the default of `@ManyToOne` and `@OneToOne`),
  with the path to them (`via`).
- Saving and removing objects through JPA also writes the join and
  collection tables of their entity (`@ManyToMany`, `@ElementCollection`
  …), and cascades along every association the `jpa` analyzer finds: also
  those on getters, in embeddables, in `orm.xml` and with Hibernate's
  `@Cascade`.
- Files below the folder of `spring.thymeleaf.prefix` (in any profile)
  with its suffix are templates with their view names, so that the UI
  flow of an application that keeps its templates elsewhere than
  `templates/` has its transitions again.
- The model of a view controller's handlers holds the attributes of the
  `@ModelAttribute` methods of each `@ControllerAdvice` that applies to
  it (`basePackages`, `basePackageClasses`, `assignableTypes`,
  `annotations`), and those that a `@ModelAttribute` method returning
  nothing adds to its `Model`, so that their pages show the data.
- A view controller method that branches on something other than an
  error check (such as a `boolean` parameter) no longer calls every path
  a success: such paths are `unspecified`, unless another path is an
  error or there is only one.
- A `void` handler method renders the view that Spring derives from each
  constant path of its mapping (`/vets/summary` gives `vets/summary`),
  unless it writes the response itself.
- `RestTemplate`, `RestClient` and `WebClient` calls whose URL was not a
  single string constant, such as `"/orders/" + id + "/items"`, were
  silently left out.

### Added

- `requests` and `publishes` links found at calls in the bytecode
  (`RestTemplate`, `RestClient`, `WebClient`, `KafkaTemplate`) carry the
  source `lines` of those calls, from the method's control flow, so that
  `sdmap query chain` can tell under which conditions they happen.

- Requirements on the environment (`SdmapSpring.Environment`): keys read
  without value or default (`@Value`, `@PropertySource`, validated
  `@ConfigurationProperties`, placeholders in configuration values and in
  unresolved contract addresses) are `required` per profile and give
  `config_source` contracts for their environment variable, system
  property and command-line argument. Secret keys are marked `secret`;
  a secret value made only of placeholders shows the names it delegates
  to (`binds`), without reading any value or default. `spring.config.import`
  and `@PropertySource` files and direct `System.getenv` and
  `System.getProperty` reads are `requires` links too.
  `SdmapSpring.ConfigValues` keeps the shape of secret values (`secret/3`).

- Kafka senders: `@SendTo` on Kafka listeners, `KafkaTemplate.send`
  (topic from a constant, or a `String` field with its `@Value`) and
  `sendDefault` (`spring.kafka.template.default-topic`) give `publishes`
  links to the topic's `channel`, so sender and listener of a topic meet.
  Placeholders in channel names are resolved per profile (one channel per
  distinct name), and a Kafka topic's namespace is its cluster from
  `spring.kafka.bootstrap-servers`. Unresolved placeholders are reported.

- Requests of Spring's HTTP clients: HTTP interfaces (`@HttpExchange`,
  `@GetExchange`, …) from their annotations, and `RestTemplate`,
  `RestClient` and `WebClient` from the URL constants in the bytecode
  (heuristic), joined to the class's base URL (`baseUrl`, `create`,
  `rootUri`, or a configured `@Value`). The namespace is the URL's host,
  so a request to `http://shop/…` meets the operations of the
  application `shop`. Placeholders are resolved per profile; a URL's user
  info, query and fragment are never used. Unresolved placeholders are
  reported (`unresolved_placeholder`).
- Served HTTP paths start with `server.servlet.context-path` and, for
  Spring MVC, `spring.mvc.servlet.path`, per profile.

- The artifact's own HTTP operations get their namespace from
  `spring.application.name`, read from `application*.properties` and
  `.yml` (classpath root and `config/`, profiles from file names and YAML
  documents) by the specification's rules for configuration values:
  values of secret keys are never used and no value is recorded; the
  operation records where its namespace came from in `resolved_from`. A
  name that differs between profiles gives one operation per name.
- `SdmapSpring.Yaml.entries/1` reads the scalar values of a YAML file along
  with its keys.

- Functional routes of Spring MVC and WebFlux, as a heuristic: in methods
  returning a `RouterFunction`, `route(GET("/path"), handler::method)`,
  `.andRoute(...)` and the builder's `GET("/path", handler::method)` give
  `http_endpoint` elements with `exposes` links (`heuristic: true`) from
  the handler method, or from the declaring method for inline lambdas.
- Message listeners: `message_channel` elements for the Kafka topics,
  RabbitMQ queues and JMS destinations named by `@KafkaListener`,
  `@RabbitListener` and `@JmsListener`, with `listens` links from the
  listener methods (method role `listener`).
- Feign clients: `remote_endpoint` elements for the service, HTTP method
  and path that `@FeignClient` interfaces request, with `requests` links
  from their methods (method role `client`).
- HTTP endpoints of JAX-RS resources (`javax.ws.rs` and `jakarta.ws.rs`):
  `@Path` on the class or on its interfaces and super classes, the HTTP
  method annotations, `@Produces` and `@Consumes`, and the artifact's only
  `@ApplicationPath` as prefix. The analyzer also applies to artifacts
  whose classes carry JAX-RS annotations.
- An EAR has no files of its own for the analyzer: no `template` or
  `resource_file` elements for its modules and `META-INF` files.
- In a WAR, the files of the web application outside `WEB-INF/classes/`,
  `WEB-INF/lib/` and `META-INF/` are found too, keyed by `/` and their path
  in the WAR: JSPs as `template` elements, whose view names come from the
  view resolvers declared in Spring XML (`InternalResourceViewResolver`,
  `UrlBasedViewResolver`, `<mvc:jsp>`), and all other files as
  `resource_file` elements. URL handler beans from Spring XML get
  `renders` links like annotated controllers.
- Each bean (a class with a stereotype, other than a custom stereotype
  annotation) is a `component` element with a `represents` link to its
  class, so views can show beans in place of their classes.
- Analyzer `spring`, building on the `jar` analyzer: HTTP endpoints,
  configuration keys (never values), database tables from schema files,
  templates, scheduled jobs and other files; `exposes`, `reads_config`,
  `injects`, `schedules` and heuristic `renders` links; the layer `spring`
  and the attribute `spring` (stereotypes, method roles) on Java elements.
- Configuration keys from `application.yml`, `application-<profile>.yml`
  and their `.yaml` forms, read by the new key-only reader `SdmapSpring.Yaml`;
  skipped lines are reported as `skipped_yaml_line`.
- Request mappings are inherited from the artifact's own interfaces and
  super classes: the class-level `@RequestMapping` and the mappings of
  implemented or overridden methods, for example from interfaces generated
  from an OpenAPI description. Their endpoints were missing before.
- Spring's own composed annotations count as the annotations they carry:
  `@AutoConfiguration`, `@SpringBootConfiguration` and `@TestConfiguration`
  as `@Configuration`; `@Named`, `@ManagedBean`, `@JsonComponent`,
  `@JacksonComponent` and `@TestComponent` as `@Component`. Such classes
  were not recognized as Spring classes before.
- The attribute `spring` on the artifact: how many Spring libraries it
  bundles and how many of its classes are Spring classes.
- The warning `no_own_spring_beans` when an artifact bundles Spring but
  none of its own classes is a bean other than the application class and
  it declares no endpoint, naming the bundled libraries of the artifact's
  own Maven group, which probably hold its code.
- The analyzer applies when the JAR shows Spring (a Spring Boot version, a
  bundled Spring library or an annotation from `org.springframework`), so
  it starts without being listed in the configuration.
- Super types, annotation classes and injected types are also looked up
  among classes that the `sdmap` analyzer bundled from the maps of the
  artifact's modules, so a controller inherits mappings from an interface
  in a module.
- WARs without Spring Boot: endpoints get the servlet path that `web.xml`
  maps `DispatcherServlet` to (such as `/app`); beans declared in the Spring
  XML files of the contexts (and their imports) get the stereotype
  `xml_bean`, their references become `injects` links and their `${...}`
  values `reads_config` links; beans named with a URL path declare `ANY`
  endpoints served by `handleRequest`/`handleRequestInternal`. XML is read
  with OTP's `xmerl_sax_parser`; files declaring entities are skipped with
  the warning `skipped_xml`, external DTDs are never loaded.
