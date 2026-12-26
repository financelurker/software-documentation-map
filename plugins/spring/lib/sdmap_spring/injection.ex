# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.Injection do
  @moduledoc """
  What Spring injects where: the beans an artifact declares, the injection
  points of its classes, and which beans arrive at each point.

  ## Beans

  A bean is declared by

    * a class with a stereotype (`SdmapSpring.Beans.stereotypes/2`) that
      may have objects, or an interface with one (a proxy, such as a
      Spring Data repository), named by its stereotype annotation or else
      like the class with a small first letter;
    * a bean of a Spring XML file, with its id and names;
    * a `@Bean` method of a class with a stereotype, named by the
      annotation or else like the method. Its type is the type the method
      returns. Its class is what the method returns according to its
      `control_flow`: the class it creates, or the function of a lambda or
      method reference. A bean whose class the code does not show (the
      result of a call, a parameter, a flow that was cut short) has no
      known class;
    * a `FactoryBean` among these: the bean is what its own `getObject()`
      returns, read in the same way.

  `@Profile` and conditions are not evaluated: every declared bean counts.

  ## Injection points

  A point of a class is a field annotated `@Autowired`, `@Inject` or
  `@Resource`, a parameter of its constructor (the only one, or those
  annotated `@Autowired` or `@Inject`), a parameter of a method annotated
  like a field, or a `@Lookup` method; fields and methods of its super
  classes count too. Points annotated `@Value` are configuration, not
  beans. A parameter belongs to the field that the constructor or setter
  stores it in (`stores`, `property`), also one of a super class that
  `super(…)` hands it to. Of a generic super class, a point has the type
  that the class gives its type parameter: `Handler<T> handler` of
  `Base<T>` is a `Handler<Order>` in `Shop extends Base<Order>`.

  ## Which beans arrive

  Spring injects beans of the point's type; for a collection, map, array,
  `Optional` or provider (`List<Strategy>`, `Map<String, Strategy>`,
  `ObjectProvider<Strategy>`) those of its element type. A bean has the
  types of its class and of the type it is declared with, with their
  super types in the map and the types those name; one that gives the
  point's type other type arguments than the point (`Handler<Order>`) is
  left out where others fit. Among the beans of the type (`choose/3`):

    1. `@Qualifier`, `@Named` or `@Resource(name = …)` at the point: the
       beans of that name or qualifier;
    2. a collection, map, array or `ObjectProvider`: all of them;
    3. the only one;
    4. the only one annotated `@Primary` (for `@Resource`, after 5);
    5. the one named like the field or parameter;
    6. otherwise all of them: the code does not tell which.

  A bean is not injected into itself where others fit.
  """

  alias SdmapJavaFlow.Classes
  alias SdmapSdk.{Element, Link}
  alias SdmapSpring.{Beans, Java}

  @autowired "org.springframework.beans.factory.annotation.Autowired"
  @inject ["jakarta.inject.Inject", "javax.inject.Inject"]
  @resource ["jakarta.annotation.Resource", "javax.annotation.Resource"]
  @named ["jakarta.inject.Named", "javax.inject.Named"]
  @value "org.springframework.beans.factory.annotation.Value"
  @qualifier "org.springframework.beans.factory.annotation.Qualifier"
  @primary "org.springframework.context.annotation.Primary"
  @lookup "org.springframework.beans.factory.annotation.Lookup"
  @bean "org.springframework.context.annotation.Bean"
  @object "java.lang.Object"

  @factories ~w(org.springframework.beans.factory.FactoryBean
                org.springframework.beans.factory.SmartFactoryBean
                org.springframework.beans.factory.config.AbstractFactoryBean)

  @all ~w(java.util.List java.util.Set java.util.Collection java.util.Map
          org.springframework.beans.factory.ObjectProvider)
  @one ~w(java.util.Optional javax.inject.Provider jakarta.inject.Provider
          org.springframework.beans.factory.ObjectFactory)

  @typedoc """
  An injection point, shaped like a field of the map: `name` (of the field
  or parameter, if known), `type`, `generic_type` and `annotations`, and
  the `field` it fills or the `method` (key) that is one (`@Lookup`).
  """
  @type point :: %{String.t() => term()}

  @doc """
  The `injects` links of the classes: from a class to each class of the
  map whose beans it gets injected, with the attribute `points` where the
  class holds them in a field or gets them from a method: `field` or
  `method`, and `beans`, the sorted keys of the classes of the beans that
  arrive there, left out where they are not known. A class without a
  stereotype has the points that are annotated; a bean also the
  parameters of its only constructor and of its `@Bean` methods, and the
  beans its Spring XML definitions refer to.
  """
  @spec injects(Java.t(), [Element.t()]) :: [Link.t()]
  def injects(java, classes) do
    beans = Enum.filter(classes, &(Beans.stereotypes(java, &1) != []))
    bean_ids = MapSet.new(beans, & &1.id)

    injected =
      for class <- classes,
          {points, others} = places(java, class, MapSet.member?(bean_ids, class.id)),
          points != [] or others != [],
          do: {class, points, others}

    # The beans of the other sources are looked at only where a class of
    # this one gets something injected.
    index =
      if injected == [],
        do: %{},
        else: index(java, beans ++ Enum.filter(java.others, &(Beans.stereotypes(java, &1) != [])))

    for {class, points, others} <- injected,
        {type, points} <- injected(index, class, points, others),
        target = java.types[type],
        target != nil and (target.id != class.id or points != []),
        attributes = if(points == [], do: %{}, else: %{"points" => points}),
        do: Link.new("injects", class.id, target.id, attributes)
  end

  # Where a class gets beans injected: its points, and for a bean the
  # types it gets without holding them in a field.
  defp places(java, class, true), do: {points(java, class, true), other_types(java, class)}
  defp places(java, class, false), do: {points(java, class, false), []}

  # The types a class gets injected at its points and otherwise, sorted,
  # each with the points of the link.
  defp injected(index, class, points, others) do
    at_points =
      for point <- points,
          {generic, mode} = wanted(generic(point)),
          {type, arguments} = Java.type_arguments(generic),
          typed = fitting(Map.get(index, type, []), class, type, arguments),
          do: {type, entry(point, arriving(typed, point, mode))}

    others = for type <- others, do: {type, nil}

    (at_points ++ others)
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Enum.sort()
    |> Enum.map(fn {type, entries} -> {type, merge(entries)} end)
  end

  # The types of the parameters of `@Bean` methods and of the beans that
  # the class's XML definitions refer to: injected, but held in no field.
  defp other_types(java, class) do
    params =
      for m <- Java.methods(java, class),
          Java.has?(java, Java.annotations(m), @bean),
          point <- parameters(m),
          not Java.has?(java, point["annotations"], @value),
          do: point |> generic() |> wanted() |> elem(0) |> erased()

    xml =
      for bean <- Map.get(java.xml_beans, class.key, []),
          ref <- bean.refs,
          type = java.xml_ids[ref],
          type != nil,
          do: type

    params ++ xml
  end

  defp entry(%{"field" => field}, beans) when is_binary(field), do: {{"field", field}, beans}
  defp entry(%{"method" => key}, beans) when is_binary(key), do: {{"method", key}, beans}
  defp entry(_point, _beans), do: nil

  # One entry per field or method, sorted; its beans are known only if
  # they are for every point that fills it.
  defp merge(entries) do
    entries
    |> Enum.reject(&is_nil/1)
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Enum.sort()
    |> Enum.map(fn {{kind, name}, beans} ->
      if Enum.all?(beans, &is_list/1),
        do: %{kind => name, "beans" => beans |> Enum.concat() |> Enum.uniq() |> Enum.sort()},
        else: %{kind => name}
    end)
  end

  # The beans of a type that fit a point of a class: not the class's own
  # bean where others fit, and none whose generic types give the type
  # other arguments than the point (`Handler<Order>`), unless none fits.
  # Type variables and wildcards fit anything.
  defp fitting(typed, class, type, arguments) do
    others = Enum.reject(typed, &(&1.classes == [class.key]))
    typed = if others == [], do: typed, else: others

    case Enum.filter(typed, fn c -> Enum.all?(c.generics, &same?(&1, type, arguments)) end) do
      [] -> typed
      fitting -> fitting
    end
  end

  defp same?(generic, type, arguments) do
    case Java.type_arguments(generic) do
      {^type, theirs} when length(theirs) == length(arguments) ->
        theirs
        |> Enum.zip(arguments)
        |> Enum.all?(fn {a, b} -> open?(a) or open?(b) or a == b end)

      _ ->
        true
    end
  end

  defp open?(type), do: String.contains?(type, "?") or not String.contains?(type, ".")

  # The keys of the classes of the beans that arrive at a point, sorted,
  # or nil where none is chosen or a chosen one has no known class.
  defp arriving(typed, point, mode) do
    case choose(typed, point, mode) do
      [] ->
        nil

      chosen ->
        if Enum.all?(chosen, &is_list(&1.classes)),
          do: chosen |> Enum.flat_map(& &1.classes) |> Enum.uniq() |> Enum.sort()
    end
  end

  @doc """
  The beans among `typed` (those of the point's type, as maps with
  `names` and, where known, `primary` and `qualifiers`) that Spring puts
  into the `point` (`name`, `annotations`), by the rules of the module
  documentation; `mode` is `:all` for a point that takes every bean of
  its type.
  """
  @spec choose([map()], point(), :one | :all) :: [map()]
  def choose(typed, point, mode \\ :one) do
    annotations = point["annotations"] || []

    case qualifier(annotations) do
      nil when mode == :all -> typed
      nil -> one(typed, point["name"], by_name?(annotations))
      name -> Enum.filter(typed, &(name in &1.names or name in Map.get(&1, :qualifiers, [])))
    end
  end

  defp one([_only] = typed, _name, _by_name?), do: typed

  defp one(typed, name, by_name?) do
    primary = Enum.filter(typed, &Map.get(&1, :primary, false))
    named = Enum.filter(typed, &(name in &1.names))

    cond do
      by_name? and named != [] -> named
      match?([_], primary) -> primary
      named != [] -> named
      true -> typed
    end
  end

  # The bean name that the annotations of a point or a bean ask for.
  defp qualifier(annotations) do
    Enum.find_value(annotations, fn a ->
      cond do
        a["type"] == @qualifier or a["type"] in @named -> Java.string(a, "value")
        a["type"] in @resource -> Java.string(a, "name")
        true -> nil
      end
    end)
  end

  defp by_name?(annotations), do: Enum.any?(annotations, &(&1["type"] in @resource))

  # The (generic) type of the beans that a point of a (generic) type
  # takes, and whether it takes all of them.
  defp wanted(type) do
    if String.ends_with?(type, "[]") do
      {String.trim_trailing(type, "[]"), :all}
    else
      case Java.type_arguments(type) do
        {raw, [_ | _] = args} when raw in @all -> {element(args), :all}
        {raw, [_ | _] = args} when raw in @one -> {element(args), :one}
        _ -> {type, :one}
      end
    end
  end

  defp element(arguments),
    do: arguments |> List.last() |> String.replace_prefix("? extends ", "")

  defp erased(type), do: type |> Java.type_arguments() |> elem(0)

  ## Beans

  # The beans that the classes with a stereotype and the Spring XML files
  # declare, by each type they can be injected as. A bean is a map of its
  # `names`, its declared `type`, all `types` it can be injected as and
  # the generic ones among them (`generics`), its `classes` (the keys of
  # the classes its objects may be of, or of the function of a lambda;
  # nil if unknown), whether it is `primary`, and its `qualifiers`.
  defp index(java, beans) do
    for candidate <- Enum.flat_map(beans, &declared(java, &1)) ++ xml(java),
        candidate <- product(java, candidate),
        type <- candidate.types,
        reduce: %{} do
      acc -> Map.update(acc, type, [candidate], &[candidate | &1])
    end
  end

  defp declared(java, class) do
    own =
      if bean_class?(class) and not Map.has_key?(java.xml_beans, class.key),
        do: [candidate(java, [Beans.bean_name(java, class)], class.key, [class.key], class)],
        else: []

    made =
      for m <- Java.methods(java, class),
          [bean | _] <- [Java.find(java, Java.annotations(m), @bean)],
          do: candidate(java, method_names(bean, m), m.attributes["returns"], returned(m), m)

    own ++ made
  end

  defp xml(java) do
    for {key, beans} <- java.xml_beans,
        class = java.types[key],
        class != nil,
        bean <- beans,
        names = Enum.filter([bean.id | bean.names], &is_binary/1),
        do: candidate(java, names, key, [key], class)
  end

  defp candidate(java, names, type, classes, element) do
    annotations = Java.annotations(element)

    typed(java, type, element.attributes["generic_returns"], classes, %{
      names: names,
      primary: Java.has?(java, annotations, @primary),
      qualifiers: annotations |> qualifier() |> List.wrap()
    })
  end

  # The candidate with its declared type and classes: all types it can be
  # injected as (those, their super types in the map and the types those
  # name; `Object` tells nothing), and the generic types among them.
  defp typed(java, type, generic, classes, candidate) do
    keys = Enum.filter([type | classes || []], &is_binary/1)

    line =
      for key <- keys,
          class = java.types[key],
          class != nil,
          c <- Java.hierarchy(java, class),
          do: c

    named =
      for %Element{key: key, attributes: a} <- line,
          name <- [key, a["super"] | Map.get(a, "interfaces", [])],
          is_binary(name),
          do: name

    generics =
      for key <- keys,
          class = java.types[key],
          class != nil,
          bounds = bounds(java, class),
          %Element{key: at, attributes: a} <- Java.hierarchy(java, class),
          name <- [a["generic_super"] | Map.get(a, "generic_interfaces") || []],
          is_binary(name),
          do: bind(name, bounds[at])

    Map.merge(candidate, %{
      type: type,
      types: Enum.uniq(keys ++ named) -- [@object],
      generics: List.wrap(generic) ++ generics,
      classes: classes
    })
  end

  # What a FactoryBean makes instead of itself; a FactoryBean without a
  # `getObject()` of its own is no candidate.
  defp product(java, candidate) do
    if Enum.any?(@factories, &(&1 in candidate.types)) do
      factory = java.types[List.first(candidate.classes || []) || candidate.type]

      case factory && get_object(java, factory) do
        %Element{attributes: a} = m ->
          [typed(java, a["returns"], a["generic_returns"], returned(m), candidate)]

        _ ->
          []
      end
    else
      [candidate]
    end
  end

  defp get_object(java, factory) do
    java
    |> Java.super_classes(factory)
    |> Enum.find_value(fn class ->
      Enum.find(Java.methods(java, class), fn m ->
        Java.method_name(m) == "getObject" and m.attributes["parameters"] == [] and
          "bridge" not in Map.get(m.attributes, "access", [])
      end)
    end)
  end

  # Objects of the class may exist, or a proxy of the interface.
  defp bean_class?(%Element{attributes: a}) do
    kind = Map.get(a, "kind", "class")
    kind == "interface" or (kind != "annotation" and "abstract" not in Map.get(a, "access", []))
  end

  defp method_names(bean, method) do
    case Enum.filter(Java.values(bean, "name") ++ Java.values(bean, "value"), &is_binary/1) do
      [] -> [Java.method_name(method)]
      names -> names
    end
  end

  # The keys of what a method returns, sorted: for each `return` of its
  # control flow the class it creates, or the function of the lambda or
  # method reference; nil if a return gives something else or the flow
  # is not whole.
  defp returned(%Element{attributes: %{"control_flow" => %{"nodes" => nodes} = flow}})
       when is_list(nodes) do
    made = for %{"kind" => "return"} = n <- nodes, key <- made(n["value"], nodes, 0), do: key

    if flow["truncated"] != true and made != [] and :unknown not in made,
      do: made |> Enum.uniq() |> Enum.sort()
  end

  defp returned(_method), do: nil

  defp made(%{"node" => i}, nodes, _depth) when is_integer(i) do
    case Enum.at(nodes, i) do
      %{"kind" => "create", "class" => class} when is_binary(class) -> [class]
      %{"kind" => "call", "lambda" => true, "method" => key} when is_binary(key) -> [key]
      _ -> [:unknown]
    end
  end

  defp made(%{"one_of" => values}, nodes, depth) when is_list(values) and depth < 8,
    do: Enum.flat_map(values, &made(&1, nodes, depth + 1))

  defp made(_value, _nodes, _depth), do: [:unknown]

  ## Injection points

  @doc """
  The injection points of a class (see the module documentation), those
  of its super classes included. With `bean?` false, the class is no
  bean of its own: only what is annotated counts, not its only
  constructor.
  """
  @spec points(Java.t(), Element.t(), boolean()) :: [point()]
  def points(java, class, bean? \\ true) do
    line = Java.super_classes(java, class)
    bounds = bounds(java, class)

    fields =
      for c <- line,
          f <- Map.get(c.attributes, "fields", []),
          "static" not in Map.get(f, "access", []),
          point?(java, f["annotations"] || [], true),
          do: f |> Map.put("field", f["name"]) |> bound(bounds[c.key])

    methods = for c <- line, p <- method_points(java, c), do: bound(p, bounds[c.key])
    Enum.uniq_by(fields, & &1["name"]) ++ constructor_points(java, class, bean?) ++ methods
  end

  # What each super class's type parameters stand for in a class, by key.
  defp bounds(java, class),
    do: Map.new(Java.lineage(java, class.key), fn {base, bound} -> {base.key, bound} end)

  # A point of a super class with its type parameters replaced; one that
  # stands for nothing known leaves the type that the compiler kept.
  defp bound(point, bound) do
    case bind(point["generic_type"], bound) do
      "?" -> Map.delete(point, "generic_type")
      type -> Map.put(point, "generic_type", type)
    end
  end

  defp bind(type, bound) when type == nil or bound == nil or bound == %{}, do: type

  defp bind(type, bound) do
    Regex.replace(~r/(?<![\w.$])[A-Za-z_$][\w$]*(?![\w.$])/, type, fn name ->
      Map.get(bound, name, name) || "?"
    end)
  end

  defp point?(java, annotations, resource?) do
    names = if resource?, do: [@autowired | @inject] ++ @resource, else: [@autowired | @inject]

    Enum.any?(names, &Java.has?(java, annotations, &1)) and
      not Java.has?(java, annotations, @value)
  end

  defp constructor_points(java, class, bean?) do
    constructors = Enum.filter(Java.methods(java, class), &(Java.method_name(&1) == "<init>"))

    injecting =
      case constructors do
        [only] when bean? -> [only]
        many -> Enum.filter(many, &point?(java, Java.annotations(&1), false))
      end

    for m <- injecting,
        {point, i} <- Enum.with_index(parameters(m)),
        not Java.has?(java, point["annotations"], @value),
        field <- with([] <- Classes.stored(java, m, i), do: [nil]),
        do: Map.put(point, "field", field)
  end

  # The points among the methods a class declares: the parameters of
  # annotated methods (of a setter with its field) and `@Lookup` methods.
  defp method_points(java, class) do
    for m <- Java.methods(java, class),
        Java.method_name(m) != "<init>",
        annotations = Java.annotations(m),
        point <- method_point(java, m, annotations),
        do: point
  end

  defp method_point(java, m, annotations) do
    cond do
      Java.has?(java, annotations, @lookup) ->
        name = Enum.find_value(Java.find(java, annotations, @lookup), &Java.string(&1, "value"))
        named = if name, do: [%{"type" => @qualifier, "values" => %{"value" => name}}], else: []

        [
          %{
            "name" => nil,
            "type" => m.attributes["returns"],
            "generic_type" => m.attributes["generic_returns"],
            "annotations" => named,
            "method" => m.key
          }
        ]

      point?(java, annotations, true) ->
        field =
          case m.attributes["property"] do
            %{"access" => "write", "name" => name} -> name
            _ -> nil
          end

        for point <- parameters(m), not Java.has?(java, point["annotations"], @value) do
          point
          |> Map.update!("annotations", &(&1 ++ annotations))
          |> Map.put("field", field)
          |> Map.update!("name", &(&1 || field))
        end

      true ->
        []
    end
  end

  # The parameters of a method, shaped like fields.
  defp parameters(%Element{attributes: a}) do
    types = Map.get(a, "parameters", [])
    generic = Map.get(a, "generic_parameters") || []
    names = Map.get(a, "parameter_names") || []
    annotations = Map.get(a, "parameter_annotations") || []

    for {type, i} <- Enum.with_index(types) do
      %{
        "name" => Enum.at(names, i),
        "type" => type,
        "generic_type" => Enum.at(generic, i),
        "annotations" => Enum.at(annotations, i) || []
      }
    end
  end

  defp generic(point), do: point["generic_type"] || point["type"]
end
