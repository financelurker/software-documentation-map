# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.Aspects do
  @moduledoc """
  Spring's declarative cross-cutting behaviour (see the specification's
  "Cross-cutting behaviour"): an `intercepts` link from a framework
  interceptor `aspect spring <concern>` (a `component` in the artifact's
  group `aspects`, see `SdmapSdk.Aspect`) to each place where it runs round
  a method of a bean. The concerns and their annotations:

  | Concern | Annotations | Switch | Settings |
  |---|---|---|---|
  | `transaction` | `@Transactional` (Spring, `jakarta.transaction`, `javax.transaction`) | `@EnableTransactionManagement`, or Spring Boot with `spring-tx` | `propagation`, `isolation`, `read_only`, `timeout`, `rollback_for`, `no_rollback_for`, `manager` |
  | `async` | `@Async` | `@EnableAsync` | `executor` |
  | `caching` | `@Cacheable`, `@CachePut`, `@CacheEvict`, `@Caching`, `@CacheConfig`; JSR-107 `@CacheResult`, `@CachePut`, `@CacheRemove`, `@CacheRemoveAll` | `@EnableCaching` | `operation`, `cache`, `key`, `condition`, `unless`, `all_entries` |
  | `retry` | Spring Retry's `@Retryable` and `@Recover`; Spring 7's `@Retryable` | `@EnableRetry`; `@EnableResilientMethods` | `max_attempts`, `max_retries`, `retry_for`, `no_retry_for`, `recover` |
  | `rate_limit` | Spring 7's `@ConcurrencyLimit` | `@EnableResilientMethods` | `limit` |
  | `security` | `@PreAuthorize`, `@PostAuthorize`, `@PreFilter`, `@PostFilter`; `@Secured`; `@RolesAllowed`, `@PermitAll`, `@DenyAll` (`jakarta`, `javax`) | `@EnableMethodSecurity` (`prePostEnabled`, `securedEnabled`, `jsr250Enabled`), or `@EnableGlobalMethodSecurity` | `pre_authorize`, `post_authorize`, `pre_filter`, `post_filter`, `secured`, `roles_allowed`, `permit_all`, `deny_all` |
  | `validation` | `@Validated` on the class, with constraints on a method's parameters or return value | Spring Boot with Hibernate Validator, or a `@Bean` of `MethodValidationPostProcessor` | `groups`, `parameters`, `return_value` |

  An interceptor runs round a method of a bean when it is switched on and
  its proxy reaches the method:

    * **On**: a class of the artifact has the switch annotation (directly
      or through a composed annotation, with the attribute named in the
      table, if any, set or on by default). Only transactions and method
      validation are switched on by Spring Boot alone, as its
      auto-configuration does, unless `@SpringBootApplication` or
      `@EnableAutoConfiguration` excludes the auto-configuration, or
      `spring.autoconfigure.exclude` names it in every profile. A link gets
      `heuristic: true` if the switch is on a class with `@Profile` or a
      `@Conditional…` annotation. A switch that is off in the artifact is
      on if an application that bundles the artifact as a library switches
      it on, by its own classes, libraries and configuration: the beans of
      a module live in the application. Annotations whose switch is off
      get the warning `aspect_not_enabled`, one per class and annotation.
    * **Proxy**: a class proxy reaches the public methods, and from
      Spring 6 (by the version of a bundled Spring library) every method
      that is neither private nor static; never a final method, and
      nothing of a final class. A JDK proxy reaches the methods that an
      interface of the class declares; Spring makes a class proxy for a
      class without an interface. Transactions, caching, Spring Retry and
      method security share Spring's auto-proxy creator: they make class
      proxies if any of their switches sets `proxyTargetClass`, or in a
      Spring Boot application unless `spring.aop.proxy-target-class` is
      `false` in every profile. `@Async` and Spring 7's resilience follow
      their own switch's `proxyTargetClass` only, method validation the
      Spring Boot property. With `mode = ASPECTJ` the code is woven
      (`mechanism: weaving`): every public method, and an annotated method
      of any visibility, but no static one.
    * **Beans**: the classes with a Spring stereotype, the classes that
      Spring XML declares as beans, and the classes of the artifact that a
      `@Bean` method returns. Annotations on other classes are ignored:
      no proxy wraps them.

  Where an annotation stands, nearest first, as Spring looks it up: the
  method, the class or one of its super classes, the method as an
  interface or super class declares it, an interface. For a method that a
  bean inherits, that class is the one that declares it, not the bean's:
  `@Transactional` on a subclass does not hold for the methods of its super
  class. Only `@Async`, Spring 7's `@Retryable` and `@ConcurrencyLimit`,
  and `@Validated` are looked up on the bean's class then too; a link that
  holds only for some of the beans that run the method names their classes
  (`scope.objects`). Each kind of
  annotation is looked up on its own (so a method's `@PreAuthorize` and
  its class's `@Secured` both hold), and may be a meta-annotation of an
  annotation of the artifact (such as `@ReadOnlyTx`). `@Validated` counts
  on the class, its super classes and interfaces only, as Spring's
  pointcut does, and only for methods with a constraint (a
  `jakarta.validation` or `javax.validation` constraint, `@Valid`, or an
  annotation of the artifact marked `@Constraint`) on a parameter
  (`parameters: true`) or on the method (`return_value: true`); not on a
  `@ConfigurationProperties` class, whose `@Validated` is for binding, as
  Spring Boot excludes it.

  If every method that the proxy reaches has the same settings of a
  concern, and the class itself is annotated, the link goes to the class
  (the coarsest place that holds for all of them); otherwise one link goes
  to each method. A link's settings are the attribute named after its
  concern, as far as the annotations set them; lists are sorted. Rules
  and expressions (SpEL) stay text and are never evaluated.

  A Spring Data repository of JPA is transactional without annotation:
  Spring's implementation (`SimpleJpaRepository`) runs its methods in
  read-only transactions, those that write (`save…`, `delete…`, `flush`)
  in writing ones. Of those, the inherited methods that the map holds
  (attribute `inherited`, see the `jar` analyzer) get a link with
  `implicit: true` in its settings. Methods that the repository declares
  itself are not transactional by default and get a link only through an
  annotation, on the method or on the repository (or an interface it
  extends), which also overrides the default of an inherited method.

  Security runs `before` the method, `after_returning` with only
  `@PostAuthorize` or `@PostFilter`, `around` with both; validation runs
  `before`, or `around` with a constrained return value; all other
  concerns run `around` (`binding: annotation`). The `order` comes from
  the switch's `order` attribute, for the pre/post annotations else from
  Spring Security's own order (`@PreFilter` 100, `@PreAuthorize` 200,
  `@PostAuthorize` 500, `@PostFilter` 600; the first of several), and is
  left out otherwise.

  A bean method that a pre/post annotation calls (`@guard.mayRead(#id)`)
  runs where the rule does: a link from it to the same place, `before` or
  `after_returning`, with the `order` after that of the rule
  (`SdmapSpring.RuleBeans`). A call whose bean or method is not found, or
  not only one, gets the warning `rule_bean_not_found`.
  """

  alias SdmapSdk.{Aspect, Diagnostic, Element, Link}
  alias SdmapSdk.Aspect.Index
  alias SdmapSpring.{Beans, Data, Java, RuleBeans}
  alias SdmapSpringConfig.Values, as: ConfigValues

  @spring_tx "org.springframework.transaction.annotation.Transactional"
  @jakarta_tx "jakarta.transaction.Transactional"
  @javax_tx "javax.transaction.Transactional"
  @enable_tx "org.springframework.transaction.annotation.EnableTransactionManagement"
  @import "org.springframework.context.annotation.Import"
  @enable_aop "org.springframework.context.annotation.EnableAspectJAutoProxy"
  @aop_auto_config "org.springframework.boot.autoconfigure.aop.AopAutoConfiguration"
  @tx_auto_config "org.springframework.boot.autoconfigure.transaction.TransactionAutoConfiguration"

  @async "org.springframework.scheduling.annotation.Async"
  @enable_async "org.springframework.scheduling.annotation.EnableAsync"

  @cache "org.springframework.cache.annotation."
  @jcache "javax.cache.annotation."
  @enable_caching "org.springframework.cache.annotation.EnableCaching"

  @retryable "org.springframework.retry.annotation.Retryable"
  @recover "org.springframework.retry.annotation.Recover"
  @enable_retry "org.springframework.retry.annotation.EnableRetry"
  @resilience "org.springframework.resilience.annotation."

  @prepost "org.springframework.security.access.prepost."
  @secured "org.springframework.security.access.annotation.Secured"
  @jsr250 ["jakarta.annotation.security.", "javax.annotation.security."]
  @method_security "org.springframework.security.config.annotation.method.configuration."

  @validated "org.springframework.validation.annotation.Validated"
  @method_validation "org.springframework.validation.beanvalidation.MethodValidationPostProcessor"
  @validation_auto_config "org.springframework.boot.autoconfigure.validation.ValidationAutoConfiguration"
  @configuration_properties "org.springframework.boot.context.properties.ConfigurationProperties"
  @constraint_prefixes ["jakarta.validation.constraints.", "javax.validation.constraints."]
  @constraints ["jakarta.validation.Constraint", "javax.validation.Constraint"]
  @valid ["jakarta.validation.Valid", "javax.validation.Valid"]

  @excluding [
    "org.springframework.boot.autoconfigure.SpringBootApplication",
    "org.springframework.boot.autoconfigure.EnableAutoConfiguration"
  ]
  @profile "org.springframework.context.annotation.Profile"
  @conditional_prefixes [
    "org.springframework.context.annotation.Conditional",
    "org.springframework.boot.autoconfigure.condition.Conditional"
  ]

  # Interfaces that do not make Spring use a JDK proxy.
  @callbacks ~w(org.springframework.beans.factory.InitializingBean
                org.springframework.beans.factory.DisposableBean
                java.io.Closeable java.lang.AutoCloseable)

  # The methods of SimpleJpaRepository that write, in transactions that
  # are not read-only; all its other methods are read-only.
  @writing ~w(save saveAll saveAndFlush saveAllAndFlush delete deleteById deleteAll
              deleteAllById deleteAllInBatch deleteInBatch deleteAllByIdInBatch flush)

  @hints %{
    transaction:
      "transactions are not switched on (@EnableTransactionManagement, or Spring Boot with spring-tx)",
    async: "asynchronous execution is not switched on (@EnableAsync)",
    caching: "caching is not switched on (@EnableCaching)",
    retry: "Spring Retry is not switched on (@EnableRetry)",
    resilience: "resilient methods are not switched on (@EnableResilientMethods)",
    pre_post: "pre/post annotations are not switched on (@EnableMethodSecurity)",
    secured: "@Secured is not switched on (@EnableMethodSecurity(securedEnabled = true))",
    jsr250:
      "JSR-250 annotations are not switched on (@EnableMethodSecurity(jsr250Enabled = true))",
    validation:
      "method validation is not switched on (Spring Boot with a Bean Validation provider, " <>
        "or a MethodValidationPostProcessor bean)"
  }

  @typedoc "What the analysis adds to the map."
  @type result :: %{
          elements: [Element.t()],
          links: [Link.t()],
          diagnostics: [Diagnostic.t()]
        }

  # How a switch reaches methods, or nil if it is off.
  @typep setup :: %{
           proxy: :class | :jdk | :woven,
           order: integer() | nil,
           heuristic: boolean(),
           version: non_neg_integer() | nil
         }

  @doc """
  The interceptors, links and warnings of the declarative cross-cutting
  behaviour of the artifact's `classes`, with `values` the configuration
  of the application (for `spring.aop.proxy-target-class` and
  `spring.autoconfigure.exclude`). `extra` adds links that other readers
  found, as `{concern, target id, options}` (such as the URL rules of
  `SdmapSpring.SecurityRules`), so that each concern has one interceptor.
  """
  @spec analyze(Java.t(), [Element.t()], ConfigValues.t(), [
          {String.t(), SdmapSpec.Id.t(), keyword()}
        ]) :: result()
  def analyze(java, classes, values, extra \\ []) do
    beans = bean_classes(java, classes)
    setups = switches(java, classes, values)

    inherited = inherited(java, beans)
    found = Enum.flat_map(concerns(), &concern_links(java, {beans, inherited}, &1, setups))

    repositories = Enum.filter(classes, &Data.jpa_repository?(java, &1))

    repository_links =
      case setups.transaction do
        nil -> []
        setup -> Enum.flat_map(repositories, &repository_links(java, &1, setup))
      end

    {rule_links, missing} = rule_links(java, classes, found)

    diagnostics =
      for {concern, rule} <- rules(),
          setups[rule.switch] == nil,
          class <- beans,
          annotated?(java, class, rule),
          uniq: true,
          do: not_enabled(java, class, concern, rule)

    result(java, found ++ repository_links ++ extra, rule_links, diagnostics ++ missing)
  end

  # The links of the bean methods that the rules of the security links in
  # `found` call, and the warnings of calls that were not found.
  defp rule_links(java, classes, found) do
    beans = RuleBeans.beans(java, classes)

    guarded =
      for {"security", to, opts} <- found, settings = opts[:settings]["security"] do
        {calls, missing} = RuleBeans.calls(java, beans, settings)

        links =
          for call <- calls, call.method.id != to do
            Aspect.intercepts(call.method.id, to, call_options(call, opts, settings))
          end

        {links, Enum.map(missing, &rule_bean_not_found(java, to, &1))}
      end

    {Enum.flat_map(guarded, &elem(&1, 0)), Enum.flat_map(guarded, &elem(&1, 1))}
  end

  # The options of a security link for a method its rule calls, right after
  # the rule, also where the switch names the order.
  defp call_options(call, opts, settings) do
    order =
      if opts[:order] == RuleBeans.order(settings), do: call.order, else: opts[:order] + 1

    opts |> Keyword.delete(:settings) |> Keyword.merge(phase: call.phase, order: order)
  end

  defp result(java, targets, rule_links, diagnostics) do
    concerns = Map.new(concerns(), &{&1.concern, &1})

    used =
      targets
      |> Enum.group_by(fn {concern, _to, _opts} -> concern end, fn {_, _, opts} ->
        opts[:mechanism]
      end)
      |> Enum.sort()
      |> Enum.map(fn {concern, mechanisms} ->
        %{
          framework: "spring",
          concern: concern,
          name: concerns[concern].name,
          mechanism: if(match?([_], Enum.uniq(mechanisms)), do: hd(mechanisms))
        }
      end)

    links =
      targets
      |> Enum.map(fn {concern, to, opts} ->
        Aspect.intercepts(Aspect.id(java.artifact, "spring", concern), to, opts)
      end)
      |> Enum.concat(rule_links)
      |> Enum.sort_by(&Link.sort_key/1)

    %{
      elements: Aspect.framework_interceptors(java.artifact, used, java.by_id),
      links: links,
      diagnostics: Enum.sort_by(diagnostics, &{&1.location["element"], &1.message})
    }
  end

  ## The concerns

  # Each concern has rules: a kind of annotation that Spring looks up on
  # its own, the switch that turns it on, how to read its settings from a
  # list of annotations, and optionally how to refine them for a method
  # (nil if it does not apply) and where it may stand (`level: :class`). For
  # a method that a bean inherits, Spring looks at the class that declares
  # it, or with `inherited: :object` at the class of the bean.
  defp concerns do
    [
      %{
        concern: "transaction",
        name: "Transactions",
        rules: [%{switch: :transaction, label: "@Transactional", read: &tx/2}]
      },
      %{
        concern: "async",
        name: "Asynchronous execution",
        rules: [%{switch: :async, label: "@Async", read: &async/2, inherited: :object}]
      },
      %{
        concern: "caching",
        name: "Caching",
        rules: [
          %{switch: :caching, label: "caching annotations", read: &caching/2, refine: &caches/4}
        ]
      },
      %{
        concern: "retry",
        name: "Retries",
        rules: [
          %{switch: :retry, label: "@Retryable", read: &spring_retry/2, refine: &recover/4},
          %{switch: :resilience, label: "@Retryable", read: &core_retry/2, inherited: :object}
        ]
      },
      %{
        concern: "rate_limit",
        name: "Concurrency limits",
        rules: [
          %{
            switch: :resilience,
            label: "@ConcurrencyLimit",
            read: &concurrency_limit/2,
            inherited: :object
          }
        ]
      },
      %{
        concern: "security",
        name: "Security",
        phase: &security_phase/1,
        rules: [
          %{switch: :pre_post, label: "@PreAuthorize", read: rule(@prepost <> "PreAuthorize")},
          %{switch: :pre_post, label: "@PostAuthorize", read: rule(@prepost <> "PostAuthorize")},
          %{switch: :pre_post, label: "@PreFilter", read: rule(@prepost <> "PreFilter")},
          %{switch: :pre_post, label: "@PostFilter", read: rule(@prepost <> "PostFilter")},
          %{switch: :secured, label: "@Secured", read: &secured/2},
          %{switch: :jsr250, label: "@RolesAllowed", read: &jsr250/2}
        ]
      },
      %{
        concern: "validation",
        name: "Method validation",
        phase: &validation_phase/1,
        rules: [
          %{
            switch: :validation,
            label: "@Validated",
            read: &validated/2,
            refine: &constrained/4,
            level: :class,
            inherited: :object,
            applies?: &validates?/2
          }
        ]
      }
    ]
  end

  defp rules, do: for(c <- concerns(), rule <- c.rules, do: {c.concern, rule})

  ## Switches: is it on, and how does it reach methods?

  @doc """
  What is switched on for the beans of the artifact, by switch
  (`:transaction`, `:aop`, `:caching` …): how it reaches methods, or nil if
  it is off. A switch that the artifact's `classes` and `values` leave off
  is on if an application that bundles the artifact switches it on
  (`switches` of `java`), because the beans of a module live in the
  application.
  """
  @spec switches(Java.t(), [Element.t()], ConfigValues.t()) :: %{atom() => reach() | nil}
  def switches(java, classes, values) do
    boot? = boot?(java, classes)
    version = spring_version(java)
    ctx = %{java: java, classes: classes, values: values, boot?: boot?, version: version}

    # Switches of Spring's shared auto-proxy creator: any proxyTargetClass
    # makes all of them use class proxies.
    shared = [
      @enable_tx,
      @enable_aop,
      @enable_caching,
      @enable_retry,
      @method_security <> "EnableMethodSecurity",
      @method_security <> "EnableGlobalMethodSecurity"
    ]

    target_class? =
      Enum.any?(shared, fn type ->
        Enum.any?(enabling(java, classes, type), fn {_class, a} ->
          Java.values(a, "proxyTargetClass") == [true]
        end)
      end)

    shared_ctx = Map.put(ctx, :target_class?, target_class?)
    own_ctx = ctx |> Map.put(:boot?, false) |> Map.put(:target_class?, false)

    %{
      transaction:
        switch(shared_ctx, @enable_tx) ||
          boot_switch(ctx, library?(java, "spring-tx"), @tx_auto_config),
      async: switch(own_ctx, @enable_async),
      caching: switch(shared_ctx, @enable_caching),
      retry: switch(shared_ctx, @enable_retry),
      resilience: switch(own_ctx, @resilience <> "EnableResilientMethods"),
      pre_post: security_switch(shared_ctx, "prePostEnabled"),
      secured: security_switch(shared_ctx, "securedEnabled"),
      jsr250: security_switch(shared_ctx, "jsr250Enabled"),
      validation:
        boot_switch(ctx, library?(java, "hibernate-validator"), @validation_auto_config) ||
          bean_switch(ctx, @method_validation),
      aop:
        switch(shared_ctx, @enable_aop) ||
          if(not every_profile?(values, "spring.aop.auto", &(&1 == "false")),
            do: boot_switch(shared_ctx, library?(java, "aspectjweaver"), @aop_auto_config)
          )
    }
    |> Map.merge(java.switches, fn _switch, own, bundling -> own || bundling end)
  end

  @typedoc """
  How a switch reaches methods: the kind of proxy (`:class`, `:jdk`, or
  `:woven` for AspectJ weaving), its `order`, whether it is only
  heuristically on, and the major version of Spring.
  """
  @type reach :: setup()

  @doc """
  How `@Aspect` beans reach methods: through `@EnableAspectJAutoProxy`, or
  Spring Boot's AOP auto-configuration (with `aspectjweaver` bundled,
  unless `spring.aop.auto` is `false` or the auto-configuration is
  excluded); nil if neither switches it on.
  """
  @spec aop_setup(Java.t(), [Element.t()], ConfigValues.t()) :: reach() | nil
  def aop_setup(java, classes, values), do: switches(java, classes, values).aop

  @doc "The classes among `classes` that are beans."
  @spec beans(Java.t(), [Element.t()]) :: [Element.t()]
  def beans(java, classes), do: bean_classes(java, classes)

  @doc """
  Whether a proxy as `setup` says reaches `method` of `class`: not a
  constructor, not `static` or `abstract`, and visible to the proxy.
  """
  @spec reachable?(Java.t(), Element.t(), Element.t(), reach()) :: boolean()
  def reachable?(java, class, method, setup), do: reachable?(java, class, method, setup, [])

  @doc """
  The methods that a proxy as `setup` says reaches on a bean of `class`:
  its own, then those it inherits, each sorted by key.
  """
  @spec reached(Java.t(), Element.t(), reach()) :: [Element.t()]
  def reached(java, class, setup) do
    methods = Java.methods(java, class) ++ Java.inherited(java, class)
    Enum.filter(methods, &reachable?(java, class, &1, setup))
  end

  # The setup of the first class with the switch annotation `type` whose
  # attribute `flag` (if any) is on, by default if `default`.
  defp switch(ctx, type, flag \\ nil, default \\ true) do
    ctx.java
    |> enabling(ctx.classes, type)
    |> Enum.find(fn {_class, a} ->
      flag == nil or
        case Java.values(a, flag) do
          [] -> default
          [value | _] -> value == true
        end
    end)
    |> case do
      nil ->
        nil

      {class, a} ->
        mode = Java.values(a, "mode") |> List.first()
        target_class = ctx.target_class? or Java.values(a, "proxyTargetClass") == [true]

        %{
          proxy: proxy(mode, target_class, ctx.boot?, ctx.values),
          order: Java.values(a, "order") |> Enum.find(&is_integer/1),
          heuristic: conditional?(class),
          version: ctx.version
        }
    end
  end

  defp security_switch(ctx, flag) do
    switch(ctx, @method_security <> "EnableMethodSecurity", flag, flag == "prePostEnabled") ||
      switch(ctx, @method_security <> "EnableGlobalMethodSecurity", flag, false)
  end

  # On in a Spring Boot application that bundles the library, unless the
  # auto-configuration is excluded.
  defp boot_switch(ctx, bundled?, auto_config) do
    if ctx.boot? and bundled? and not excluded?(ctx.java, ctx.classes, ctx.values, auto_config) do
      %{
        proxy: proxy(nil, false, true, ctx.values),
        order: nil,
        heuristic: false,
        version: ctx.version
      }
    end
  end

  # On through a `@Bean` method that returns `type`.
  defp bean_switch(ctx, type) do
    Enum.find_value(ctx.classes, fn class ->
      if Enum.any?(
           Java.methods(ctx.java, class),
           &(Beans.bean_method?(ctx.java, &1) and &1.attributes["returns"] == type)
         ) do
        %{proxy: :jdk, order: nil, heuristic: conditional?(class), version: ctx.version}
      end
    end)
  end

  defp enabling(java, classes, type) do
    for class <- classes, a <- Java.find(java, Java.annotations(class), type), do: {class, a}
  end

  defp proxy(%{"constant" => "ASPECTJ"}, _target_class, _boot?, _values), do: :woven
  defp proxy(_mode, true, _boot?, _values), do: :class

  defp proxy(_mode, false, true, values) do
    if every_profile?(values, "spring.aop.proxy-target-class", &(&1 == "false")),
      do: :jdk,
      else: :class
  end

  defp proxy(_mode, false, false, _values), do: :jdk

  defp boot?(java, classes) do
    java.artifact.attributes["layout"] == "spring-boot" or
      Enum.any?(classes, &("application" in Beans.stereotypes(java, &1)))
  end

  defp library?(java, artifact_id),
    do: Enum.any?(libraries(java), fn {artifact, _version} -> artifact == artifact_id end)

  # The major version of Spring's core libraries (`spring-core`,
  # `spring-context`, `spring-tx` …, not Spring Boot's or Spring Data's),
  # the lowest if they differ, if any says it.
  defp spring_version(java) do
    java
    |> libraries()
    |> Enum.filter(fn {artifact, _} ->
      artifact in ~w(spring-core spring-context spring-beans spring-aop spring-tx)
    end)
    |> Enum.map(fn {_, version} -> major(version) end)
    |> Enum.reject(&is_nil/1)
    |> Enum.min(fn -> nil end)
  end

  # The bundled libraries as {artifact id, version}: from their Maven
  # coordinates, or, without them, from a file name `<name>-<version>.jar`.
  defp libraries(java) do
    for e <- Map.values(java.by_id),
        e.type == "library",
        lib = coordinates(e),
        lib != nil,
        do: lib
  end

  defp coordinates(%{attributes: %{"group" => _, "artifact" => a} = attrs}),
    do: {a, attrs["version"]}

  defp coordinates(%{attributes: %{"group" => _}}), do: nil

  defp coordinates(%{attributes: attrs}) do
    case Regex.run(~r/\A([a-z][a-z0-9-]*?)-(\d[\w.]*)\.jar\z/, Path.basename(attrs["path"] || "")) do
      [_, artifact, version] -> {artifact, version}
      nil -> nil
    end
  end

  defp major(version) when is_binary(version) do
    case Integer.parse(version) do
      {n, _} -> n
      :error -> nil
    end
  end

  defp major(_version), do: nil

  defp excluded?(java, classes, values, auto_config) do
    by_annotation =
      Enum.any?(classes, fn class ->
        for(
          type <- @excluding,
          a <- Java.find(java, Java.annotations(class), type),
          name <- Java.values(a, "exclude") ++ Java.values(a, "excludeName"),
          do: class_name(name)
        )
        |> Enum.member?(auto_config)
      end)

    by_annotation or
      every_profile?(values, "spring.autoconfigure.exclude", fn v ->
        auto_config in (v |> String.split(",") |> Enum.map(&String.trim/1))
      end)
  end

  defp class_name(%{"class" => name}), do: name
  defp class_name(name) when is_binary(name), do: name
  defp class_name(_other), do: nil

  # Whether the key has a value in every profile and each satisfies `pred`.
  defp every_profile?(values, key, pred) do
    case ConfigValues.value(values, key) do
      [] -> false
      candidates -> Enum.all?(candidates, &pred.(&1.value))
    end
  end

  defp conditional?(class) do
    Enum.any?(Java.annotations(class), fn a ->
      a["type"] == @profile or
        Enum.any?(@conditional_prefixes, &String.starts_with?(a["type"], &1))
    end)
  end

  ## Beans and their methods

  defp bean_classes(java, classes) do
    produced =
      for class <- classes,
          m <- Java.methods(java, class),
          Beans.bean_method?(java, m),
          into: MapSet.new(),
          do: m.attributes["returns"]

    imported =
      for class <- classes,
          a <- Java.find(java, Java.annotations(class), @import),
          %{"class" => name} <- Java.values(a, "value"),
          into: produced,
          do: name

    classes
    |> Enum.filter(fn class ->
      class.attributes["kind"] == "class" and
        (Beans.stereotypes(java, class) != [] or Map.has_key?(java.xml_beans, class.key) or
           MapSet.member?(imported, class.key))
    end)
  end

  defp annotated?(java, class, rule) do
    applies?(rule, java, class) and annotated_in_hierarchy?(java, class, rule)
  end

  defp applies?(%{applies?: applies?}, java, class), do: applies?.(java, class)
  defp applies?(_rule, _java, _class), do: true

  defp annotated_in_hierarchy?(java, class, rule) do
    Enum.any?(Java.hierarchy(java, class), fn c ->
      rule.read.(java, Java.annotations(c)) != nil or
        (rule[:level] != :class and
           Enum.any?(Java.methods(java, c), &(rule.read.(java, Java.annotations(&1)) != nil)))
    end)
  end

  # The links of a concern, as {concern, target id, options}: to a class
  # if every method its proxy reaches has the same settings and the class
  # itself is annotated, else to each method. A method that several beans
  # inherit gets one link, which names the classes of the beans it is for
  # (`scope.objects`) if these are not all that run it.
  defp concern_links(java, {beans, inherited}, concern, setups) do
    case Enum.filter(concern.rules, &(setups[&1.switch] != nil)) do
      [] -> []
      rules -> concern_links(java, beans, inherited, concern, rules, setups)
    end
  end

  defp concern_links(java, beans, inherited, concern, rules, setups) do
    index = Index.new(java.by_id, [])
    annotated = Enum.filter(beans, fn class -> Enum.any?(rules, &annotated?(java, class, &1)) end)

    methods =
      for class <- annotated,
          m <- Java.methods(java, class) ++ inherited.of[class.id],
          {settings, setup} = effective(java, class, m, rules, setups),
          reachable?(java, class, m, setup, rules),
          do: {m, {class.key, settings, setup}}

    by_class =
      methods
      |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
      |> Enum.map(fn {m, found} -> {m, shared(found, Map.get(inherited.running, m.id, []))} end)
      |> Enum.sort_by(fn {m, _} -> m.key end)
      |> Enum.group_by(fn {m, _} -> m.parent end)

    for {class_id, found} <- Enum.sort(by_class),
        {to, {settings, setup, scope}} <- class_links(java, index, class_id, found, rules),
        do: {concern.concern, to, options(concern, settings, setup, scope)}
  end

  # What holds for a method on the beans that run it: the settings, the
  # setup and, if it is not for all of them, the classes of those it is for.
  # Where their settings differ, those of the first by its name.
  defp shared(found, running) do
    case found |> Enum.reject(fn {_, settings, _} -> settings == nil end) |> Enum.sort() do
      [] ->
        {_, nil, setup} = hd(found)
        {nil, setup, nil}

      [{_, settings, setup} | _] = chosen ->
        keys = Enum.map(chosen, &elem(&1, 0))
        {settings, setup, if(running -- keys != [], do: %{"objects" => keys})}
    end
  end

  # The methods that each bean inherits, by its id (`of`), and the keys of
  # the classes of all beans that run each of these methods (`running`).
  defp inherited(java, beans) do
    of = Map.new(beans, &{&1.id, Java.inherited(java, &1)})
    keys = MapSet.new(beans, & &1.key)
    methods = for class <- beans, m <- of[class.id], do: {m, class.key}

    running =
      for {m, inheriting} <- Enum.group_by(methods, &elem(&1, 0), &elem(&1, 1)), into: %{} do
        owner = m.key |> String.split("#") |> hd()
        {m.id, if(owner in keys, do: [owner | inheriting], else: inheriting)}
      end

    %{of: of, running: running}
  end

  defp class_links(java, index, class_id, [{method, _} | _] = found, rules) do
    annotations = java |> Java.owner(method) |> Java.annotations()
    own? = Enum.any?(rules, &(&1.read.(java, annotations) != nil))
    ids = for {m, _} <- found, do: m.id

    with true <- own?,
         [{settings, setup, nil}] when settings != nil <-
           found |> Enum.uniq_by(&elem(&1, 1)) |> Enum.map(&elem(&1, 1)),
         true <- covers?(index, class_id, ids, setup) do
      [{class_id, {settings, setup, %{"methods" => method_scope(setup)}}}]
    else
      _ -> for {m, {settings, _, _} = how} <- found, settings != nil, do: {m.id, how}
    end
  end

  # The settings of a method by every rule, merged, and the setup of the
  # first rule that gives some (of the first rule if none gives any).
  defp effective(java, class, method, rules, setups) do
    rules
    |> Enum.map(fn rule ->
      settings =
        case lookup(java, looked_at(java, class, method, rule), method, rule) do
          nil -> nil
          found -> refine(rule, java, class, method, found)
        end

      {settings, setups[rule.switch]}
    end)
    |> Enum.reject(fn {settings, _} -> settings == nil end)
    |> case do
      [] ->
        {nil, setups[hd(rules).switch]}

      [{_, setup} | _] = all ->
        {Enum.reduce(all, %{}, fn {s, _}, acc -> Map.merge(acc, s, &merge/3) end), setup}
    end
  end

  defp looked_at(_java, class, _method, %{inherited: :object}), do: class
  defp looked_at(java, _class, method, _rule), do: Java.owner(java, method)

  defp merge(_key, a, b) when is_list(a) and is_list(b), do: Enum.sort(Enum.uniq(a ++ b))
  defp merge(_key, _a, b), do: b

  defp refine(%{refine: refine}, java, class, method, settings),
    do: refine.(java, class, method, settings)

  defp refine(_rule, _java, _class, _method, settings), do: settings

  # Where Spring finds an annotation for a method, nearest first: the
  # method, its class and super classes, the method in an interface or
  # super class, an interface. At `level: :class`, only the classes.
  defp lookup(java, class, method, rule) do
    read = &rule.read.(java, Java.annotations(&1))
    hierarchy = Java.hierarchy(java, class)
    interfaces = Enum.filter(hierarchy, &(&1.attributes["kind"] == "interface"))

    if rule[:level] == :class do
      Enum.find_value(Java.super_classes(java, class), read) ||
        Enum.find_value(interfaces, read)
    else
      signature = Java.signature(method)

      read.(method) ||
        Enum.find_value(Java.super_classes(java, class), read) ||
        Enum.find_value(tl(hierarchy), &(declared(java, &1, signature) |> read_some(read))) ||
        Enum.find_value(interfaces, read)
    end
  end

  defp declared(java, class, signature),
    do: Enum.find(Java.methods(java, class), &(Java.signature(&1) == signature))

  defp read_some(nil, _read), do: nil
  defp read_some(element, read), do: read.(element)

  defp reachable?(java, class, method, setup, rules) do
    access = method.attributes["access"] || []

    cond do
      String.starts_with?(Java.method_name(method), "<") -> false
      "static" in access or "abstract" in access -> false
      true -> reaches?(setup.proxy, java, class, method, access, setup.version, rules)
    end
  end

  # AspectJ weaves an annotated method of any visibility, and the public
  # methods of an annotated class.
  defp reaches?(:woven, java, _class, method, access, _version, rules),
    do:
      "public" in access or
        Enum.any?(
          rules,
          &(&1[:level] != :class and &1.read.(java, Java.annotations(method)) != nil)
        )

  defp reaches?(:jdk, java, class, method, access, version, rules) do
    if interfaces?(java, class),
      do: "private" not in access and declared_by_interface?(java, class, method),
      else: reaches?(:class, java, class, method, access, version, rules)
  end

  defp reaches?(:class, _java, class, _method, access, version, _rules) do
    cond do
      "private" in access -> false
      "final" in access or "final" in (class.attributes["access"] || []) -> false
      "public" in access -> true
      true -> (version || 0) >= 6
    end
  end

  # Whether the class implements an interface that makes Spring use a JDK
  # proxy.
  defp interfaces?(java, class) do
    java
    |> Java.super_classes(class)
    |> Enum.flat_map(&(&1.attributes["interfaces"] || []))
    |> Enum.any?(&(&1 not in @callbacks and not String.ends_with?(&1, "Aware")))
  end

  defp declared_by_interface?(java, class, method) do
    signature = Java.signature(method)

    java
    |> Java.hierarchy(class)
    |> Enum.filter(&(&1.attributes["kind"] == "interface"))
    |> Enum.any?(fn i -> Enum.any?(Java.methods(java, i), &(Java.signature(&1) == signature)) end)
  end

  @doc """
  The rules of `scope.methods` for the methods that the proxy of `setup`
  reaches in a class: never constructors, `abstract` or `static` methods;
  a class proxy from Spring 6 every other method that is neither
  `private` nor `final`, before Spring 6 and woven only public ones. A
  JDK proxy reaches at most what a class proxy reaches.
  """
  @spec method_scope(setup()) :: map()
  def method_scope(%{proxy: proxy, version: version}) when proxy in [:class, :jdk] do
    if (version || 0) >= 6,
      do: %{"access_none" => ~w(abstract final private static), "initializers" => false},
      else: public_scope()
  end

  def method_scope(_setup), do: public_scope()

  defp public_scope,
    do: %{
      "access_any" => ["public"],
      "access_none" => ~w(abstract final static),
      "initializers" => false
    }

  @doc """
  Whether a link to the class `class_id` with the `scope.methods` of
  `setup` stands for exactly the methods `ids`, as
  `SdmapSdk.Aspect.Index` reads it.
  """
  @spec covers?(Index.t(), String.t(), [String.t()], setup()) :: boolean()
  def covers?(index, class_id, ids, setup) do
    link = Link.new("intercepts", "", class_id, %{"scope" => %{"methods" => method_scope(setup)}})
    Index.places(index, link) == Enum.sort(ids)
  end

  defp options(concern, settings, setup, scope) do
    phase = if concern[:phase], do: concern.phase.(settings), else: "around"
    order = setup.order || RuleBeans.order(settings)

    [
      phase: phase,
      mechanism: if(setup.proxy == :woven, do: "weaving", else: "proxy"),
      binding: "annotation",
      stage: "invocation"
    ] ++
      if(order, do: [order: order], else: []) ++
      if(setup.heuristic, do: [heuristic: true], else: []) ++
      if(settings == %{}, do: [], else: [settings: %{concern.concern => settings}]) ++
      if(scope, do: [scope: scope], else: [])
  end

  ## Reading annotations: each returns the settings (a map) or nil

  # The settings of the first transactional annotation.
  defp tx(java, annotations) do
    Enum.find_value([@spring_tx, @jakarta_tx, @javax_tx], fn type ->
      case Java.find(java, annotations, type) do
        [a | _] -> tx_settings(type, a)
        [] -> nil
      end
    end)
  end

  defp tx_settings(@spring_tx, a) do
    compact(%{
      "propagation" => constant(a, "propagation"),
      "isolation" => constant(a, "isolation"),
      "read_only" => a |> Java.values("readOnly") |> List.first(),
      "timeout" => integer(a, "timeout"),
      "rollback_for" => classes(a, "rollbackFor") ++ strings(a, "rollbackForClassName"),
      "no_rollback_for" => classes(a, "noRollbackFor") ++ strings(a, "noRollbackForClassName"),
      "manager" => Java.string(a, "transactionManager") || Java.string(a, "value")
    })
  end

  defp tx_settings(_jakarta_or_javax, a) do
    compact(%{
      "propagation" => constant(a, "value"),
      "rollback_for" => classes(a, "rollbackOn"),
      "no_rollback_for" => classes(a, "dontRollbackOn")
    })
  end

  defp async(java, annotations) do
    case Java.find(java, annotations, @async) do
      [a | _] -> compact(%{"executor" => Java.string(a, "value")})
      [] -> nil
    end
  end

  # Spring's caching annotations and JSR-107's, also inside `@Caching`.
  defp caching(java, annotations) do
    operations =
      for a <- annotations,
          op <- [a | nested_operations(java, a)],
          settings <- cache_operations(java, op),
          do: settings

    case operations do
      [] ->
        nil

      [single] ->
        single

      many ->
        many
        |> Enum.map(&Map.take(&1, ~w(operation cache all_entries)))
        |> Enum.reduce(&Map.merge(&2, &1, fn k, a, b -> merge(k, a, b) end))
    end
  end

  defp nested_operations(java, annotation) do
    for caching <- Java.find(java, [annotation], @cache <> "Caching"),
        name <- ~w(cacheable put evict),
        n <- Java.values(caching, name),
        is_map(n),
        do: n
  end

  @cache_operations [
    {@cache <> "Cacheable", "cacheable"},
    {@cache <> "CachePut", "put"},
    {@cache <> "CacheEvict", "evict"},
    {@jcache <> "CacheResult", "cacheable"},
    {@jcache <> "CachePut", "put"},
    {@jcache <> "CacheRemove", "evict"},
    {@jcache <> "CacheRemoveAll", "evict"}
  ]

  defp cache_operations(java, annotation) do
    for {type, operation} <- @cache_operations, a <- Java.find(java, [annotation], type) do
      compact(%{
        "operation" => [operation],
        "cache" => strings(a, "value") ++ strings(a, "cacheNames") ++ strings(a, "cacheName"),
        "key" => Java.string(a, "key"),
        "condition" => Java.string(a, "condition"),
        "unless" => Java.string(a, "unless"),
        "all_entries" =>
          if(Java.values(a, "allEntries") == [true] or type == @jcache <> "CacheRemoveAll",
            do: true
          )
      })
    end
  end

  # Operations without a cache name use the class's `@CacheConfig`.
  defp caches(java, class, _method, settings) do
    if Map.has_key?(settings, "cache") do
      settings
    else
      defaults =
        Enum.find_value(Java.super_classes(java, class), &cache_config(java, &1))

      compact(Map.put(settings, "cache", defaults || []))
    end
  end

  defp cache_config(java, class) do
    names =
      for a <- Java.find(java, Java.annotations(class), @cache <> "CacheConfig"),
          name <- strings(a, "cacheNames"),
          do: name

    if names != [], do: names
  end

  defp spring_retry(java, annotations) do
    case Java.find(java, annotations, @retryable) do
      [a | _] ->
        compact(%{
          "max_attempts" => integer(a, "maxAttempts"),
          "retry_for" => classes(a, "retryFor") ++ classes(a, "value") ++ classes(a, "include"),
          "no_retry_for" => classes(a, "noRetryFor") ++ classes(a, "exclude"),
          "recover" => Java.string(a, "recover")
        })

      [] ->
        nil
    end
  end

  # Without a named recovery method, the class's `@Recover` methods.
  defp recover(java, class, _method, settings) do
    if Map.has_key?(settings, "recover") do
      settings
    else
      names =
        for m <- Java.methods(java, class),
            Java.find(java, Java.annotations(m), @recover) != [],
            do: Java.method_name(m)

      compact(Map.put(settings, "recover", names))
    end
  end

  defp core_retry(java, annotations) do
    case Java.find(java, annotations, @resilience <> "Retryable") do
      [a | _] ->
        compact(%{
          "max_retries" => integer(a, "maxRetries"),
          "retry_for" => classes(a, "includes") ++ classes(a, "value"),
          "no_retry_for" => classes(a, "excludes")
        })

      [] ->
        nil
    end
  end

  defp concurrency_limit(java, annotations) do
    case Java.find(java, annotations, @resilience <> "ConcurrencyLimit") do
      [a | _] -> compact(%{"limit" => integer(a, "value") || integer(a, "limit")})
      [] -> nil
    end
  end

  # A pre/post annotation's rule, as text.
  defp rule(type) do
    key =
      type
      |> String.replace_prefix(@prepost, "")
      |> Macro.underscore()

    fn java, annotations ->
      case Java.find(java, annotations, type) do
        [a | _] -> compact(%{key => Java.string(a, "value") || ""})
        [] -> nil
      end
    end
  end

  defp secured(java, annotations) do
    case Java.find(java, annotations, @secured) do
      [a | _] -> %{"secured" => a |> strings("value") |> Enum.uniq() |> Enum.sort()}
      [] -> nil
    end
  end

  # The nearest JSR-250 annotation.
  defp jsr250(java, annotations) do
    Enum.find_value(@jsr250, fn prefix ->
      cond do
        (a = List.first(Java.find(java, annotations, prefix <> "RolesAllowed"))) != nil ->
          %{"roles_allowed" => a |> strings("value") |> Enum.uniq() |> Enum.sort()}

        Java.find(java, annotations, prefix <> "DenyAll") != [] ->
          %{"deny_all" => true}

        Java.find(java, annotations, prefix <> "PermitAll") != [] ->
          %{"permit_all" => true}

        true ->
          nil
      end
    end)
  end

  defp security_phase(settings) do
    pre? =
      Enum.any?(
        ~w(pre_authorize pre_filter secured roles_allowed deny_all permit_all),
        &Map.has_key?(settings, &1)
      )

    post? = Enum.any?(~w(post_authorize post_filter), &Map.has_key?(settings, &1))

    cond do
      pre? and post? -> "around"
      post? -> "after_returning"
      true -> "before"
    end
  end

  defp validated(java, annotations) do
    case Java.find(java, annotations, @validated) do
      [a | _] -> compact(%{"groups" => classes(a, "value")})
      [] -> nil
    end
  end

  # Only methods with a constraint on a parameter or on the method.
  defp constrained(java, _class, method, settings) do
    parameters? =
      Enum.any?(method.attributes["parameter_annotations"] || [], fn annotations ->
        Enum.any?(annotations, &constraint?(java, &1))
      end)

    return? = Enum.any?(Java.annotations(method), &constraint?(java, &1))

    if parameters? or return? do
      settings
      |> Map.merge(
        compact(%{"parameters" => parameters? || nil, "return_value" => return? || nil})
      )
    end
  end

  defp constraint?(java, annotation) do
    type = annotation["type"] || ""

    type in @valid or Enum.any?(@constraint_prefixes, &String.starts_with?(type, &1)) or
      Enum.any?(@constraints, &(Java.find(java, [annotation], &1) != []))
  end

  # Method validation: a class with a constrained method, but no
  # `@ConfigurationProperties` class, whose `@Validated` is for binding.
  defp validates?(java, class) do
    Java.find(java, Java.annotations(class), @configuration_properties) == [] and
      Enum.any?(Java.methods(java, class), &(constrained(java, class, &1, %{}) != nil))
  end

  defp validation_phase(settings),
    do: if(settings["return_value"], do: "around", else: "before")

  defp constant(a, name) do
    case Java.values(a, name) do
      [%{"constant" => c} | _] when is_binary(c) -> String.downcase(c)
      _ -> nil
    end
  end

  defp integer(a, name), do: a |> Java.values(name) |> Enum.find(&is_integer/1)

  defp classes(a, name),
    do: a |> Java.values(name) |> Enum.map(&class_name/1) |> Enum.filter(&is_binary/1)

  defp strings(a, name), do: a |> Java.values(name) |> Enum.filter(&is_binary/1)

  defp compact(map) do
    for {k, v} <- map, v != nil, v != [], into: %{} do
      {k, if(is_list(v), do: v |> Enum.uniq() |> Enum.sort(), else: v)}
    end
  end

  ## Spring Data

  # A repository's methods: the settings of an annotation on the method or
  # on the repository (or an interface it extends), else, for a method it
  # inherits from Spring Data, those of SimpleJpaRepository.
  defp repository_links(java, repository, setup) do
    own = Enum.find_value(Java.hierarchy(java, repository), &tx(java, Java.annotations(&1)))
    # Spring Data's own interceptor: no order of @EnableTransactionManagement.
    setup = %{setup | proxy: :class, order: nil}
    transaction = hd(concerns())

    for m <- Java.methods(java, repository),
        settings = tx(java, Java.annotations(m)) || own || implicit(m),
        settings != nil,
        do: {"transaction", m.id, options(transaction, settings, setup, false)}
  end

  defp implicit(method) do
    cond do
      not inherited_from_data?(method) -> nil
      Java.method_name(method) in @writing -> %{"implicit" => true}
      true -> %{"implicit" => true, "read_only" => true}
    end
  end

  defp inherited_from_data?(method) do
    Enum.any?(
      method.attributes["inherited"] || [],
      &String.starts_with?(&1, "org.springframework.data.")
    )
  end

  ## Warnings

  defp not_enabled(java, class, _concern, rule) do
    Diagnostic.warning(
      :aspect_not_enabled,
      "#{class.key}: #{rule.label} has no effect: #{@hints[rule.switch]}",
      %{"source" => java.artifact.source, "item" => "artifact", "element" => class.id}
    )
  end

  defp rule_bean_not_found(java, id, call) do
    Diagnostic.warning(
      :rule_bean_not_found,
      "#{java.by_id[id].key}: the security rule calls #{call}, but not exactly one such bean method is in the map",
      %{"source" => java.artifact.source, "item" => "artifact", "element" => id}
    )
  end
end
