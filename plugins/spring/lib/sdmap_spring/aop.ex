# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.Aop do
  @moduledoc """
  Spring AOP with `@Aspect` beans, as cross-cutting behaviour (see the
  specification's "Cross-cutting behaviour"): an `intercepts` link from
  each advice method (`@Before` → `before`, `@AfterReturning` →
  `after_returning`, `@AfterThrowing` → `after_throwing`, `@After` →
  `after`, `@Around` → `around`) to the methods of beans that its pointcut
  selects, with `binding: pattern` and the pointcut as written.

  Pointcuts are read and matched with `SdmapAspectJ.Pointcut`: inline in
  the advice annotation (`value`, or `pointcut` of `@AfterReturning` and
  `@AfterThrowing`), or named by `@Pointcut` methods of any class of the
  artifact (`service()` in the same class or one above it,
  `com.shop.Pointcuts.service()` elsewhere). An aspect also has the advice
  of its super classes, and an abstract pointcut is the one that the aspect
  gives. What is known about the types in a pointcut comes from
  `SdmapJavaFlow.Types`. Parameters that a pointcut binds (`@annotation(audited)`,
  `args(id, ..)`) take the types of the advice's or pointcut method's
  parameters, by their names in the class file or in `argNames`.

  Only methods that the proxy reaches are linked: methods of beans that
  are not aspects themselves, as `SdmapSpring.Aspects` decides for the
  switch of `@EnableAspectJAutoProxy`, `<aop:aspectj-autoproxy/>` or
  Spring Boot's AOP auto-configuration. Where every method that the proxy
  reaches in a class is selected, the link goes to the class; where that
  holds for every Spring component of a package (at least two), to the
  package, with `scope: {"represented_by": {"framework": "spring"}}`.
  A method that a bean inherits, also a `default` method of an interface,
  is selected as Spring does: `execution`, `within` and `@within` go by
  the class that declares it, `bean`, `target` and `@target` by the bean.
  If the pointcut does not select it for every bean that runs it, the link
  names the classes of those beans (`scope.objects`).
  `order` comes from `@Order` on the aspect. A selection that depends on
  the run (`this`, `target`, `args`, `@target`, `@args`, or a declaring
  type that only a super-type matches), or on something not known, gives
  heuristic links: to the class, if that holds for all of its methods, else
  to the methods.

  Spring checks `bean()` when it creates the bean, up to the first method
  that is selected, and takes it as true for the others when they are
  called. So in a class with a selected method, others are possible where
  only a `bean()` rules them out.

  Whether an advice goes on to the method (`proceeds`) comes from its code
  (`SdmapJavaFlow.Reaching`): `@Around` advice calls `proceed()` always,
  possibly or never, and `@Before` advice that always throws never does.
  `@AfterReturning` advice is not linked where the method never returns, or
  never returns what the advice takes (`returning`).

  Warnings: `unresolved_pointcut` for a pointcut that does not parse, or
  that needs `cflow`, `if()` or another designator that Spring AOP does
  not support (nothing is linked: Spring never runs the advice), or that
  names an unknown pointcut (what the rest of it selects is possible; if
  the rest limits nothing, nothing is linked);
  `aspect_not_enabled` for aspects without a switch, or that are not
  beans; `aspect_not_supported` for what is not read yet: `<aop:config>`
  in XML, and `Advisor`, `MethodInterceptor`, `ProxyFactoryBean` and
  auto-proxy-creator beans.
  """

  alias SdmapAspectJ.Pointcut
  alias SdmapJavaArchive.{ClassFile, Descriptor}
  alias SdmapJavaFlow.{Reaching, Types}
  alias SdmapSdk.{Aspect, Diagnostic, Element, Enrichment, Link}
  alias SdmapSdk.Aspect.Index
  alias SdmapSpring.{Aspects, Beans, Java, WebAspects}

  @aspectj "org.aspectj.lang.annotation."
  @aspect @aspectj <> "Aspect"
  @pointcut @aspectj <> "Pointcut"
  @advices %{
    (@aspectj <> "Before") => "before",
    (@aspectj <> "AfterReturning") => "after_returning",
    (@aspectj <> "AfterThrowing") => "after_throwing",
    (@aspectj <> "After") => "after",
    (@aspectj <> "Around") => "around"
  }
  @join_points ~w(org.aspectj.lang.JoinPoint org.aspectj.lang.ProceedingJoinPoint
                  org.aspectj.lang.JoinPoint$StaticPart)
  @proceeding "org.aspectj.lang.ProceedingJoinPoint"
  @order "org.springframework.core.annotation.Order"
  @unsupported_types [
    "org.springframework.aop.Advisor",
    "org.springframework.aop.support.DefaultPointcutAdvisor",
    "org.springframework.aop.support.NameMatchMethodPointcutAdvisor",
    "org.springframework.aop.support.RegexpMethodPointcutAdvisor",
    "org.springframework.aop.aspectj.AspectJExpressionPointcutAdvisor",
    "org.aopalliance.intercept.MethodInterceptor",
    "org.springframework.aop.framework.ProxyFactoryBean",
    "org.springframework.aop.framework.autoproxy.BeanNameAutoProxyCreator",
    "org.springframework.aop.framework.autoproxy.DefaultAdvisorAutoProxyCreator"
  ]
  @spring_scope %{"represented_by" => %{"framework" => "spring"}}

  @typedoc "What the analysis adds to the map."
  @type result :: %{
          links: [Link.t()],
          enrichments: [Enrichment.t()],
          diagnostics: [Diagnostic.t()]
        }

  @typedoc "A file of the artifact: its path and content."
  @type file :: %{path: String.t(), content: binary()}

  @doc """
  The `intercepts` links, the steps `proceed` of the advice and the
  warnings of the `@Aspect` beans among the
  artifact's `classes`; `read` gives a class's bytes, `files` are the
  artifact's files (for XML), `values` the configuration.
  """
  @spec analyze(
          Java.t(),
          [Element.t()],
          WebAspects.reader(),
          [file()],
          SdmapSpringConfig.Values.t()
        ) ::
          result()
  def analyze(java, classes, read, files, values) do
    aspects = Enum.filter(classes, &aspect?(java, &1))
    xml = xml(files)
    setup = Aspects.aop_setup(java, classes, values) || xml_setup(java, classes, values, xml)
    unsupported = unsupported(java, classes, xml)

    cond do
      aspects == [] ->
        %{links: [], enrichments: [], diagnostics: unsupported}

      setup == nil ->
        warnings = unsupported ++ Enum.map(aspects, &not_enabled/1)
        %{links: [], enrichments: [], diagnostics: warnings}

      true ->
        {links, steps, warnings} = advise(java, classes, read, aspects, setup)
        diagnostics = sort_diagnostics(unsupported ++ warnings)
        %{links: links, enrichments: steps, diagnostics: diagnostics}
    end
  end

  # A class is an aspect if its super class is one, too.
  defp aspect?(java, class),
    do: Enum.any?(Java.hierarchy(java, class), &Java.has?(java, Java.annotations(&1), @aspect))

  defp sort_diagnostics(diagnostics),
    do: diagnostics |> Enum.uniq() |> Enum.sort_by(&{&1.location["element"], &1.message})

  ## Switches and what is not read yet

  defp xml(files) do
    for f <- files,
        String.ends_with?(String.downcase(f.path), ".xml"),
        is_binary(f.content),
        do: f
  end

  # `<aop:aspectj-autoproxy/>` switches it on as `@EnableAspectJAutoProxy`
  # does.
  defp xml_setup(java, classes, values, xml) do
    if Enum.any?(xml, &String.contains?(&1.content, ":aspectj-autoproxy")) do
      class_proxies? =
        Enum.any?(xml, &(&1.content =~ ~r/aspectj-autoproxy[^>]*proxy-target-class="true"/))

      %{
        proxy: if(class_proxies?, do: :class, else: :jdk),
        order: nil,
        heuristic: false,
        version: (Aspects.aop_setup(java, classes, values) || %{version: nil}).version
      }
    end
  end

  defp unsupported(java, classes, xml) do
    in_xml =
      for f <- xml,
          String.contains?(f.content, ":config") and String.contains?(f.content, "/schema/aop"),
          do:
            Diagnostic.warning(
              :aspect_not_supported,
              "#{f.path}: <aop:config> is not read yet; its advice is not linked",
              %{"source" => java.artifact.source, "item" => "artifact", "entry" => f.path}
            )

    beans =
      for class <- classes,
          m <- Java.methods(java, class),
          Beans.bean_method?(java, m),
          m.attributes["returns"] in @unsupported_types or
            implements_unsupported?(java, m.attributes["returns"]),
          do:
            warning(
              :aspect_not_supported,
              "#{class.key}: #{Java.method_name(m)} creates a #{short(m.attributes["returns"])}, " <>
                "which is not read yet; its advice is not linked",
              class
            )

    components =
      for class <- Aspects.beans(java, classes),
          Enum.any?(WebAspects.supertypes(java, class), &(&1 in @unsupported_types)),
          do:
            warning(
              :aspect_not_supported,
              "#{class.key} is an AOP Alliance interceptor or advisor, which is not read yet; " <>
                "its advice is not linked",
              class
            )

    in_xml ++ beans ++ components
  end

  defp implements_unsupported?(java, type) do
    case java.types[type] do
      nil -> false
      class -> Enum.any?(WebAspects.supertypes(java, class), &(&1 in @unsupported_types))
    end
  end

  defp short(type), do: type |> String.split(".") |> List.last()

  defp not_enabled(aspect) do
    warning(
      :aspect_not_enabled,
      "#{aspect.key}: @Aspect is not switched on (@EnableAspectJAutoProxy, " <>
        "or Spring Boot with aspectjweaver)",
      aspect
    )
  end

  ## Advice

  defp advise(java, classes, read, aspects, setup) do
    beans = Aspects.beans(java, classes)
    aspect_keys = MapSet.new(aspects, & &1.key)
    bean_keys = MapSet.new(beans, & &1.key)

    {bean_aspects, other_aspects} = Enum.split_with(aspects, &(&1.key in bean_keys))
    extended = for a <- bean_aspects, c <- Java.hierarchy(java, a), into: MapSet.new(), do: c.key

    not_beans =
      for a <- other_aspects,
          a.key not in extended,
          do: warning(:aspect_not_enabled, "#{a.key}: an @Aspect that is not a bean", a)

    {advices, failed} =
      bean_aspects
      |> Enum.flat_map(&advices(java, &1))
      |> Enum.map(&prepare(java, &1))
      |> Enum.split_with(&is_map_key(&1, :pointcut))

    types = Types.new(java)
    {advices, steps} = proceeds(java, types, advices)
    throws? = Enum.any?(advices, &Pointcut.uses?(&1.pointcut, :throws))
    throws = if throws?, do: &throws(read, &1), else: fn _ -> %{} end
    returned? = Enum.any?(advices, &(&1.phase == "after_returning"))
    fails? = if returned?, do: &(not Reaching.returns?(&1)), else: fn _ -> false end
    targets = targets(java, beans, aspect_keys, setup, {throws, fails?})
    places = {packages(java, targets, setup), running(targets)}
    lookup = &Types.get(types, &1)

    {links, warnings} =
      advices
      |> Enum.map(&advice_links(java, &1, targets, places, lookup, setup))
      |> Enum.unzip()

    {links |> List.flatten() |> unique() |> Enum.sort_by(&Link.sort_key/1), steps(steps),
     not_beans ++ failed ++ List.flatten(warnings)}
  end

  # Two aspects may have the same advice of a super class.
  defp unique(links) do
    links
    |> Enum.sort_by(&{&1.attributes["heuristic"] == true, &1.attributes["order"] || :none})
    |> Enum.uniq_by(&Link.sort_key/1)
  end

  # The advice methods of an aspect, its own and those of its super
  # classes.
  defp advices(java, aspect) do
    for class <- Java.hierarchy(java, aspect),
        m <- Java.methods(java, class),
        {type, phase} <- Enum.sort(@advices),
        [a | _] <- [Java.find(java, Java.annotations(m), type)],
        do: %{
          aspect: aspect,
          method: m,
          phase: phase,
          expression: expression(a),
          order: order(java, aspect),
          returning: Java.string(a, "returning"),
          scope: scope(aspect, class, m, a)
        }
  end

  # Where advice goes on to what it intercepts, as steps of its control
  # flow.
  defp steps(places) do
    for {id, nodes} <- Enum.sort(places) do
      steps = for i <- nodes, do: %{"layer" => "spring", "kind" => "proceed", "nodes" => [i]}
      Enrichment.new(id, attributes: %{"steps" => steps})
    end
  end

  # The advice with `proceeds`: what its code says about going on to the
  # method it intercepts, or `nil` if it always does; and the nodes where
  # it goes on, by method.
  defp proceeds(java, types, advices) do
    asked =
      for %{phase: "around", method: m} <- advices,
          index = Enum.find_index(parameter_types(m), &(&1 == @proceeding)),
          index != nil,
          uniq: true,
          do: {m, index}

    proceed? = &String.starts_with?(&1, @proceeding <> "#proceed(")
    {outcomes, places} = Reaching.parameters(java, types, asked, proceed?)
    around = Map.new(outcomes, fn {{id, _}, outcome} -> {id, outcome} end)
    {for(a <- advices, do: Map.put(a, :proceeds, proceeds(a, around))), places}
  end

  defp proceeds(%{phase: "around", method: m}, around) do
    case Map.get(around, m.id, :never) do
      :always -> nil
      outcome -> Atom.to_string(outcome)
    end
  end

  defp proceeds(%{phase: "before", method: m}, _around),
    do: if(Reaching.returns?(m), do: nil, else: "never")

  defp proceeds(_advice, _around), do: nil

  # Where a pointcut stands: named ones are looked up from the aspect.
  defp scope(aspect, class, method, annotation) do
    %{bindings: bindings(method, annotation), package: package(class.key), scope: aspect.key}
  end

  # The advice with its pointcut, or the warning that it cannot be read.
  defp prepare(java, advice) do
    case Pointcut.parse(advice.expression || "") do
      {:ok, pointcut} ->
        prepared = Pointcut.prepare(pointcut, advice.scope, &named(java, &1, &2, &3))
        Map.put(advice, :pointcut, prepared)

      {:error, reason} ->
        unresolved(advice, "does not parse: #{reason}")
    end
  end

  defp expression(a) do
    pointcut = Java.string(a, "pointcut")
    value = Java.string(a, "value")
    if pointcut in [nil, ""], do: value, else: pointcut
  end

  # Parameter names by `argNames`, or from the class file, as types; `nil`
  # if they are not known.
  defp bindings(method, annotation) do
    types = parameter_types(method)

    names =
      case Java.string(annotation, "argNames") do
        text when is_binary(text) and text != "" ->
          text |> String.split(",") |> Enum.map(&String.trim/1)

        _ ->
          method.attributes["parameter_names"]
      end

    cond do
      types == [] ->
        %{}

      is_list(names) and length(names) == length(types) ->
        for {name, type} <- Enum.zip(names, types),
            type not in @join_points,
            into: %{},
            do: {name, type}

      true ->
        nil
    end
  end

  defp parameter_types(method) do
    case Descriptor.method(method.attributes["descriptor"] || "") do
      {:ok, {params, _returns}} -> params
      :error -> method.attributes["parameters"] || []
    end
  end

  # The `@Pointcut` method that an expression in the class `scope` names:
  # `service()` in the class or above it, `Pointcuts.service()` elsewhere.
  defp named(java, scope, name, arity) do
    {classes, method} =
      case Regex.run(~r/\A(.*)\.([^.]+)\z/s, name) do
        nil -> {[scope], name}
        [_, type, method] -> {type_names(type, scope), method}
      end

    Enum.find_value(classes, :error, fn class ->
      with %Element{} = found <- java.types[class], do: named_in(java, found, method, arity)
    end)
  end

  defp named_in(java, class, method, arity) do
    methods =
      for c <- Java.hierarchy(java, class),
          m <- Java.methods(java, c),
          Java.method_name(m) == method,
          length(parameter_types(m)) == arity,
          do: {c, m}

    Enum.find_value(methods, fn {c, m} ->
      with [a | _] <- Java.find(java, Java.annotations(m), @pointcut),
           {:ok, pointcut} <- Pointcut.parse(Java.string(a, "value") || "") do
        {:ok, pointcut, scope(class, c, m, a)}
      else
        _ -> nil
      end
    end)
  end

  # What a type name may stand for: a class, a nested class (`Outer.Inner`),
  # one of the same package or one nested in the same class.
  defp type_names(type, scope) do
    for name <- [type, package(scope) <> "." <> type, scope <> "$" <> type],
        nested <- nested_names(name),
        do: nested
  end

  defp nested_names(name) do
    case Regex.run(~r/\A(.*)\.([^.]+)\z/s, name) do
      [_, outer, inner] -> [name | Enum.map(nested_names(outer), &(&1 <> "$" <> inner))]
      nil -> [name]
    end
  end

  ## Join points

  # The methods that the proxy reaches, also inherited ones, as join points,
  # by the class of the bean; `whole` tells whether a link to the class
  # stands for exactly its own.
  defp targets(java, beans, aspect_keys, setup, {throws, fails?}) do
    index = Index.new(java.by_id, [])

    reached =
      for class <- beans,
          class.key not in aspect_keys,
          methods = Aspects.reached(java, class, setup),
          methods != [],
          do: {class, methods}

    # Each once, however many beans inherit it.
    methods = for {_, methods} <- reached, m <- methods, uniq: true, do: m
    owners = Enum.group_by(methods, & &1.parent)

    join_points =
      for {_id, [first | _] = own} <- owners,
          throws = throws.(Java.owner(java, first)),
          m <- own,
          into: %{} do
        {m.id, {m, join_point(m, throws)}}
      end

    failing = for m <- methods, fails?.(m), into: MapSet.new(), do: m.id

    for {class, methods} <- reached do
      own = for m <- methods, m.parent == class.id, do: m.id

      %{
        class: class,
        bean: Beans.bean_name(java, class),
        methods: for(m <- methods, do: join_points[m.id]),
        failing: failing,
        whole: own != [] and Aspects.covers?(index, class.id, own, setup)
      }
    end
  end

  # The keys of the classes of the beans that each method runs for.
  defp running(targets) do
    for(%{class: class, methods: methods} <- targets, {m, _} <- methods, do: {m.id, class.key})
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
  end

  defp join_point(m, throws) do
    a = m.attributes
    {parameters, returns} = signature(m)
    generic = a["generic_parameters"] || []
    generic = if length(generic) == length(parameters), do: generic, else: parameters

    Pointcut.method(%{
      name: Java.method_name(m),
      parameters: Enum.zip_with(generic, parameters, &generic/2),
      returns: generic(a["generic_returns"] || returns, returns),
      modifiers: a["access"] || [],
      annotations: Java.annotations(m),
      parameter_annotations: a["parameter_annotations"] || [],
      throws: throws[Java.signature(m)]
    })
  end

  # The type with its type arguments; a type variable as what it stands for.
  defp generic(generic, erased), do: if(String.contains?(generic, "<"), do: generic, else: erased)

  # The exceptions that the methods of a class declare, by signature.
  defp throws(read, class) do
    with {:ok, bytes} <- read.(class), {:ok, parsed} <- ClassFile.parse(bytes) do
      Map.new(parsed.methods, &{&1.name <> &1.descriptor, &1.throws})
    else
      _ -> %{}
    end
  end

  ## Links

  defp advice_links(java, advice, targets, places, lookup, setup) do
    case Pointcut.unsupported(advice.pointcut) do
      [] ->
        selected =
          for t <- targets,
              {_, outcomes} <- [select(advice.pointcut, t, lookup)],
              outcomes = returning(advice, t, outcomes, lookup),
              outcomes != [],
              do: {t, outcomes}

        possible = for {_, o} <- selected, {_, {:maybe, reason}} <- o, uniq: true, do: reason
        unresolved = for {_, o} <- selected, {_, {:unresolved, r}} <- o, uniq: true, do: r

        warnings =
          Enum.map(possible, &possible(advice, &1)) ++
            Enum.map(unresolved, &unresolved(advice, &1))

        {links(java, advice, selected, places, setup), warnings}

      names ->
        {[], Enum.map(names, &unsupported(advice, &1))}
    end
  end

  # The methods of a target that a pointcut may select, with the outcome.
  defp select(pointcut, target, lookup) do
    selected = outcomes(pointcut, target, target.bean, lookup)

    cond do
      selected == [] ->
        nil

      Pointcut.uses?(pointcut, :bean) and length(selected) < length(target.methods) ->
        known = MapSet.new(selected, &elem(&1, 0))
        others = outcomes(pointcut, target, :unknown, lookup)
        {target, selected ++ for({m, _} <- others, m not in known, do: {m, :maybe})}

      true ->
        {target, selected}
    end
  end

  # The outcomes for `@AfterReturning` advice: only of methods that return,
  # and that may return what the advice takes.
  defp returning(%{phase: "after_returning"} = advice, target, outcomes, lookup) do
    for {m, o} <- outcomes,
        m.id not in target.failing,
        returned = returned(advice, m, lookup),
        returned != :no,
        do: {m, if(returned == :yes, do: o, else: possibly(o))}
  end

  defp returning(_advice, _target, outcomes, _lookup), do: outcomes

  defp returned(%{returning: name}, _method, _lookup) when name in [nil, ""], do: :yes

  defp returned(%{returning: name, scope: %{bindings: %{} = bindings}}, method, lookup)
       when is_map_key(bindings, name),
       do: Pointcut.returned(bindings[name], elem(signature(method), 1), lookup)

  defp returned(_advice, _method, _lookup), do: :maybe

  defp possibly(:yes), do: :maybe
  defp possibly(outcome), do: outcome

  defp outcomes(pointcut, %{class: %{id: id, key: key}} = target, bean, lookup) do
    own = Pointcut.on_class(pointcut, key, bean, lookup)

    if Pointcut.none?(own) do
      []
    else
      target.methods
      |> Enum.chunk_by(fn {m, _} -> m.parent end)
      |> Enum.flat_map(fn
        [{%{parent: ^id}, _} | _] = methods ->
          matched(own, methods)

        [{m, _} | _] = methods ->
          owner = m.key |> String.split("#") |> hd()
          pointcut |> Pointcut.on_class(key, bean, lookup, owner) |> matched(methods)
      end)
    end
  end

  defp matched(pointcut, methods),
    do: for({m, jp} <- methods, o = Pointcut.match(pointcut, jp), o != :no, do: {m, o})

  # A link to a package (its Spring components) or a class where the
  # pointcut surely selects exactly the methods that the link stands for,
  # or possibly each of a class, else a link to each selected method. A
  # method that several beans run, by inheritance, gets one link, which
  # names the classes of those it is selected for (`scope.objects`) if
  # these are not all of them.
  defp links(java, advice, selected, {packages, running}, setup) do
    by_class = selected |> chosen(running) |> Enum.group_by(fn {m, _} -> m.parent end)
    beans = MapSet.new(selected, fn {%{class: class}, _} -> class.id end)

    inherited =
      for {id, methods} <- by_class, id not in beans, {m, how} <- methods, do: {m, how}

    selected =
      for {target, _} <- selected,
          [_ | _] = outcomes <- [Enum.sort_by(by_class[target.class.id] || [], &elem(&1, 0).key)],
          do: {target, outcomes, whole(target, outcomes)}

    whole = for {t, _, :yes} <- selected, do: t.class.id
    packages = for {id, classes} <- packages, classes -- whole == [], do: id
    scope = Map.put(@spring_scope, "methods", Aspects.method_scope(setup))
    in_package? = &(&1.parent in packages and component?(java, &1))

    others =
      for {%{class: class}, _, _} = s <- selected,
          not in_package?.(class),
          link <- class_links(advice, s, setup),
          do: link

    for(p <- packages, do: link(advice, p, setup, scope: scope)) ++
      others ++ method_links(advice, inherited, setup)
  end

  # The selected methods, each with whether that is sure for all the beans
  # it is selected for, and their classes if other beans run it too.
  defp chosen(selected, running) do
    chosen =
      for {%{class: class}, outcomes} <- selected,
          {m, o} <- outcomes,
          not match?({:unresolved, _}, o),
          do: {m, {class.key, o == :yes}}

    chosen
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Map.new(fn {m, beans} ->
      keys = beans |> Enum.map(&elem(&1, 0)) |> Enum.sort()
      objects = if length(keys) < length(running[m.id]), do: keys
      {m, {Enum.all?(beans, &elem(&1, 1)), objects}}
    end)
  end

  defp class_links(advice, {_, outcomes, nil}, setup), do: method_links(advice, outcomes, setup)

  defp class_links(advice, {%{class: class}, _, whole}, setup) do
    scope = %{"methods" => Aspects.method_scope(setup)}
    [link(advice, class.id, setup, scope: scope, heuristic: whole == :maybe)]
  end

  defp method_links(advice, outcomes, setup) do
    for {m, {sure?, objects}} <- outcomes do
      scope = if objects, do: %{"objects" => objects}
      link(advice, m.id, setup, heuristic: not sure?, scope: scope)
    end
  end

  # Whether one link to the class says the same as links to its methods.
  defp whole(target, outcomes) do
    own = Enum.count(target.methods, fn {m, _} -> m.parent == target.class.id end)

    if target.whole and length(outcomes) == own do
      case outcomes |> Enum.map(&elem(&1, 1)) |> Enum.uniq() do
        [{true, nil}] -> :yes
        [{false, nil}] -> :maybe
        _ -> nil
      end
    end
  end

  # The packages with at least two Spring components among the targets,
  # each with the ids of all components whose methods a link to the package
  # with `@spring_scope` stands for.
  defp packages(java, targets, setup) do
    index = Index.new(java.by_id, [])
    scope = %{"methods" => Aspects.method_scope(setup)}

    for %{class: class} <- targets,
        component?(java, class),
        match?(%{type: "namespace"}, java.by_id[class.parent]),
        uniq: true do
      class.parent
    end
    |> Enum.map(fn package_id ->
      classes =
        index
        |> Index.places(Link.new("intercepts", "", package_id, %{"scope" => scope}))
        |> Enum.map(&java.by_id[&1].parent)
        |> Enum.uniq()
        |> Enum.filter(&component?(java, java.by_id[&1]))

      {package_id, classes}
    end)
    |> Enum.filter(fn {_, classes} -> length(classes) >= 2 end)
  end

  # A class that a Spring component represents: a stereotype bean.
  defp component?(java, %Element{type: "unit"} = class),
    do: class.attributes["kind"] == "class" and Beans.stereotypes(java, class) != []

  defp component?(_java, _element), do: false

  defp link(advice, to, setup, opts) do
    Aspect.intercepts(advice.method.id, to,
      phase: advice.phase,
      mechanism: if(setup.proxy == :woven, do: "weaving", else: "proxy"),
      binding: "pattern",
      stage: "invocation",
      pattern: advice.expression,
      order: advice.order,
      heuristic: opts[:heuristic] || setup.heuristic,
      proceeds: advice.proceeds,
      scope: opts[:scope]
    )
  end

  defp order(java, aspect) do
    java
    |> Java.hierarchy(aspect)
    |> Enum.flat_map(&Java.annotations/1)
    |> Enum.filter(&(&1["type"] == @order))
    |> Enum.flat_map(&Java.values(&1, "value"))
    |> Enum.find(&is_integer/1)
  end

  # A method's parameter and return types, from its descriptor.
  defp signature(m) do
    case Descriptor.method(m.attributes["descriptor"] || "") do
      {:ok, {params, returns}} -> {params, returns}
      :error -> {m.attributes["parameters"] || [], m.attributes["returns"] || "void"}
    end
  end

  defp package(class_key) do
    class_key |> String.split(".") |> Enum.drop(-1) |> Enum.join(".")
  end

  ## Diagnostics

  defp possible(advice, reason),
    do: pointcut(advice, "(#{reason}); what the rest of it selects is linked as possible")

  defp unresolved(advice, reason),
    do: pointcut(advice, "(#{reason}); nothing is linked where it depends on that")

  defp unsupported(advice, name),
    do: pointcut(advice, "(#{name}); Spring never runs such advice, so nothing is linked")

  defp pointcut(advice, why) do
    warning(
      :unresolved_pointcut,
      "#{advice.aspect.key}: #{Java.method_name(advice.method)} has the pointcut " <>
        "#{inspect(advice.expression)}, which cannot be resolved #{why}",
      advice.aspect
    )
  end

  defp warning(code, message, class),
    do:
      Diagnostic.warning(code, message, %{
        "source" => class.source,
        "item" => "artifact",
        "element" => class.id
      })
end
