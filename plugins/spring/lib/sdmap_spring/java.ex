# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.Java do
  @moduledoc """
  An index over the Java elements of one artifact, as the `jar` analyzer
  found them, with helpers to read their annotations.

  Classes that the `sdmap` analyzer bundled from the maps of the
  artifact's modules, and the classes of the other `jar` sources of the
  map, serve as super types, annotation classes and injected types, so
  that a controller can inherit mappings from an interface in a module;
  endpoints and components still come from the artifact's own classes.

  Annotations are matched by their class name. An annotation class of the
  artifact itself (or of a bundled module) that is annotated with a Spring
  annotation counts as that annotation too (a meta-annotation, such as a custom `@Service`-like
  stereotype), through any number of levels.

  Spring itself is not analyzed, so the meta-annotations of Spring's own
  composed annotations that matter for Spring's view of a class come from a
  fixed table (`spring_meta_annotations/0`): `@AutoConfiguration` and
  `@SpringBootConfiguration` are configurations; JSR-330 `@Named`,
  JSR-250 `@ManagedBean`, `@JsonComponent`, `@JacksonComponent` and
  `@TestComponent` are components; the `@GrpcService` annotations of Spring
  gRPC and grpc-spring (`net.devh`) and LogNet's `@GRpcService` are
  services.
  """

  alias SdmapJavaFlow.Classes
  alias SdmapSdk.Element

  @configuration %{
    "type" => "org.springframework.context.annotation.Configuration",
    "values" => %{}
  }
  @component %{"type" => "org.springframework.stereotype.Component", "values" => %{}}
  @service %{"type" => "org.springframework.stereotype.Service", "values" => %{}}

  @spring_meta %{
    "org.springframework.boot.autoconfigure.AutoConfiguration" => [@configuration],
    "org.springframework.boot.SpringBootConfiguration" => [@configuration],
    "org.springframework.boot.test.context.TestConfiguration" => [@configuration],
    "jakarta.inject.Named" => [@component],
    "javax.inject.Named" => [@component],
    "jakarta.annotation.ManagedBean" => [@component],
    "javax.annotation.ManagedBean" => [@component],
    "org.springframework.boot.jackson.JsonComponent" => [@component],
    "org.springframework.boot.jackson.JacksonComponent" => [@component],
    "org.springframework.boot.test.context.TestComponent" => [@component],
    "org.springframework.grpc.server.service.GrpcService" => [@service],
    "net.devh.boot.grpc.server.service.GrpcService" => [@service],
    "org.lognet.springboot.grpc.GRpcService" => [@service]
  }

  @enforce_keys [:artifact, :classes, :types, :methods_of, :by_id]
  defstruct [
    :artifact,
    :classes,
    :types,
    :methods_of,
    :by_id,
    others: [],
    xml_beans: %{},
    xml_ids: %{},
    prefix: "",
    switches: %{}
  ]

  @typedoc """
  * `classes`: the artifact's own classes, by name
  * `types`: those, the classes bundled from referenced maps of its
    modules and the classes of the other `jar` sources of the map (own
    classes win on equal names, then bundled ones, then the first source
    by id), by name, for looking up super types, annotation classes and
    injected types
  * `others`: the classes of the other `jar` sources among them, sorted
    by name
  * `methods_of`: the methods of all of them, by class id
  * `by_id`: the artifact's own elements
  * `xml_beans`: beans declared in Spring XML files (`SdmapSpring.War`), by
    class name, and `xml_ids`: their classes by bean id and name; those of
    the artifact and, behind them, those of the other `jar` sources
  * `prefix`: the servlet path that `web.xml` maps Spring MVC to, or `""`
  * `switches`: what the applications that bundle the artifact switch on
    (see `SdmapSpring.Aspects.switches/3`)
  """
  @type t :: %__MODULE__{
          artifact: Element.t(),
          classes: %{String.t() => Element.t()},
          types: %{String.t() => Element.t()},
          others: [Element.t()],
          methods_of: %{SdmapSpec.Id.t() => [Element.t()]},
          by_id: %{SdmapSpec.Id.t() => Element.t()},
          xml_beans: %{String.t() => [SdmapSpring.War.bean()]},
          xml_ids: %{String.t() => String.t()},
          prefix: String.t(),
          switches: %{atom() => SdmapSpring.Aspects.reach() | nil}
        }

  @doc """
  Indexes the elements below `artifact`, from the elements of the map: its
  own, those that the `sdmap` analyzer bundled below its libraries from
  the maps of its modules, and those of the other `jar` sources of the
  map, given by the ids of `sources`.
  """
  @spec index(Element.t(), [Element.t()], [String.t()]) :: t()
  def index(artifact, elements, sources \\ []) do
    by_source = Enum.group_by(elements, & &1.source)
    own = Map.get(by_source, artifact.source, [])
    bundled = bundled(artifact, elements)

    # The elements of the other `jar` sources, first source by id first.
    others =
      for id <- Enum.sort(sources),
          id != artifact.source,
          e <- Map.get(by_source, id, []),
          do: e

    classes = for e <- own, e.type == "unit", into: %{}, do: {e.key, e}
    bundled_classes = for e <- bundled, e.type == "unit", into: %{}, do: {e.key, e}
    known = Map.merge(bundled_classes, classes)

    other_classes =
      for e <- others, e.type == "unit", not is_map_key(known, e.key), reduce: %{} do
        acc -> Map.put_new(acc, e.key, e)
      end

    methods_of =
      (own ++ bundled ++ others)
      |> Enum.filter(&(&1.type == "function"))
      |> Enum.group_by(& &1.parent)
      |> Map.new(fn {parent, methods} -> {parent, Enum.sort_by(methods, & &1.key)} end)

    %__MODULE__{
      artifact: artifact,
      classes: classes,
      types: Map.merge(other_classes, known),
      others: other_classes |> Map.values() |> Enum.sort_by(& &1.key),
      methods_of: methods_of,
      by_id: Map.new(own, &{&1.id, &1})
    }
  end

  # Elements of other sources below the artifact that carry the attribute
  # `origin`: what was bundled from referenced maps.
  defp bundled(artifact, elements) do
    children = Enum.group_by(elements, & &1.parent)

    artifact.id
    |> descendants(children, [])
    |> Enum.filter(&(&1.source != artifact.source and Map.has_key?(&1.attributes, "origin")))
  end

  defp descendants(id, children, acc) do
    Enum.reduce(Map.get(children, id, []), acc, &descendants(&1.id, children, [&1 | &2]))
  end

  @doc """
  The table of Spring's own composed annotations and the annotations they
  carry, by class name.
  """
  @spec spring_meta_annotations() :: %{String.t() => [map()]}
  def spring_meta_annotations, do: @spring_meta

  @doc "The classes, sorted by name."
  @spec classes(t()) :: [Element.t()]
  def classes(java), do: java.classes |> Map.values() |> Enum.sort_by(& &1.key)

  @doc "See `SdmapJavaFlow.Classes.hierarchy/2`."
  @spec hierarchy(t(), Element.t()) :: [Element.t()]
  defdelegate hierarchy(java, class), to: Classes

  @doc "See `SdmapJavaFlow.Classes.methods/2`."
  @spec methods(t(), Element.t()) :: [Element.t()]
  defdelegate methods(java, class), to: Classes

  @doc "See `SdmapJavaFlow.Classes.inherited/2`."
  @spec inherited(t(), Element.t()) :: [Element.t()]
  defdelegate inherited(java, class), to: Classes

  @doc "See `SdmapJavaFlow.Classes.method/2`."
  @spec method(t(), String.t()) :: Element.t() | nil
  defdelegate method(java, key), to: Classes

  @doc "See `SdmapJavaFlow.Classes.signature/1`."
  @spec signature(Element.t()) :: String.t()
  defdelegate signature(method), to: Classes

  @doc """
  The class or interface that declares a method, also one of another
  source, as `hierarchy/2` finds it.
  """
  @spec owner(t(), Element.t()) :: Element.t()
  def owner(java, method), do: java.types[method.key |> String.split("#", parts: 2) |> hd()]

  @doc "The class and its super classes that belong to the artifact, nearest first."
  @spec super_classes(t(), Element.t()) :: [Element.t()]
  def super_classes(java, class), do: super_classes(java, class, %{})

  defp super_classes(java, class, seen) do
    if Map.has_key?(seen, class.key) do
      []
    else
      case java.types[class.attributes["super"]] do
        nil -> [class]
        parent -> [class | super_classes(java, parent, Map.put(seen, class.key, true))]
      end
    end
  end

  @max_lineage 5

  @doc """
  The super classes of a class that the index knows, nearest first, at
  most #{@max_lineage} levels up, each with its type parameters bound to
  the type arguments the class below gives it (`generic_super`): a class
  as written there, the name of a type variable that the class itself
  leaves open, or nil for a parameter that gets no argument.
  """
  @spec lineage(t(), String.t()) :: [{Element.t(), %{String.t() => String.t() | nil}}]
  def lineage(java, key), do: lineage(java, java.types[key], %{}, 0)

  defp lineage(_java, nil, _bound, _depth), do: []
  defp lineage(_java, _class, _bound, depth) when depth > @max_lineage, do: []

  defp lineage(java, class, bound, depth) do
    super = class.attributes["generic_super"] || class.attributes["super"]

    case super && java.types[super |> type_arguments() |> elem(0)] do
      nil ->
        []

      base ->
        {_raw, args} = type_arguments(super)
        args = Enum.map(args, &Map.get(bound, &1, &1))
        params = base.attributes["type_parameters"] || []
        bound = Map.new(params, &{&1, nil}) |> Map.merge(Map.new(Enum.zip(params, args)))
        [{base, bound} | lineage(java, base, bound, depth + 1)]
    end
  end

  @doc """
  The instance fields of a class and of its super classes that the index
  knows, by name (a subclass's field hides one of its super class), as
  the `jar` analyzer recorded them (`name`, `type`, `generic_type` …).
  """
  @spec fields(t(), Element.t()) :: %{String.t() => map()}
  def fields(java, class) do
    java
    |> super_classes(class)
    |> Enum.reverse()
    |> Enum.flat_map(&(&1.attributes["fields"] || []))
    |> Enum.reject(&("static" in (&1["access"] || [])))
    |> Map.new(&{&1["name"], &1})
  end

  @doc """
  The class a field refers to: its type, or for a generic type its last
  type argument (the element of a collection, the value of a map),
  without its own type arguments.

      iex> SdmapSpring.Java.element_type(%{"type" => "java.util.Map", "generic_type" => "java.util.Map<java.lang.String, com.x.Item<?>>"})
      "com.x.Item"

      iex> SdmapSpring.Java.element_type(%{"type" => "com.x.Customer"})
      "com.x.Customer"
  """
  @spec element_type(map()) :: String.t() | nil
  def element_type(field) do
    case field["generic_type"] do
      generic when is_binary(generic) ->
        case type_arguments(generic) do
          {raw, []} ->
            raw

          {_raw, args} ->
            args
            |> List.last()
            |> String.replace_prefix("? extends ", "")
            |> type_arguments()
            |> elem(0)
        end

      _ ->
        field["type"]
    end
  end

  @doc """
  A generic type as written in the map (`generic_interfaces`,
  `generic_type` …), `Raw<A, B<C>>`, as its raw class and its type
  arguments as written; a type without arguments has none.

      iex> SdmapSpring.Java.type_arguments("com.x.Repo<com.x.Owner, java.util.List<java.lang.Long>>")
      {"com.x.Repo", ["com.x.Owner", "java.util.List<java.lang.Long>"]}

      iex> SdmapSpring.Java.type_arguments("java.lang.String")
      {"java.lang.String", []}
  """
  @spec type_arguments(String.t()) :: {String.t(), [String.t()]}
  def type_arguments(type) do
    case String.split(type, "<", parts: 2) do
      [raw, rest] ->
        if String.ends_with?(rest, ">"),
          do: {raw, split_arguments(String.slice(rest, 0..-2//1))},
          else: {raw, []}

      [raw] ->
        {raw, []}
    end
  end

  defp split_arguments(text) do
    {parts, current, _depth} =
      text
      |> String.graphemes()
      |> Enum.reduce({[], "", 0}, fn
        ",", {parts, current, 0} -> {[current | parts], "", 0}
        "<", {parts, current, d} -> {parts, current <> "<", d + 1}
        ">", {parts, current, d} -> {parts, current <> ">", d - 1}
        c, {parts, current, d} -> {parts, current <> c, d}
      end)

    [current | parts] |> Enum.reverse() |> Enum.map(&String.trim/1)
  end

  @doc "The method's name, from its key `Class#name(descriptor)`."
  @spec method_name(Element.t()) :: String.t()
  def method_name(method) do
    [_class, rest] = String.split(method.key, "#", parts: 2)
    rest |> String.split("(", parts: 2) |> hd()
  end

  @doc """
  The source line of a call site (`SdmapJavaArchive.ClassFile.call_sites/2`)
  in the method: the line of the matching `call` node of the method's
  `control_flow`, as recorded by the `jar` analyzer, or `nil` if the
  method has no control flow, it was cut short, or it holds no line.
  """
  @spec call_line(
          Element.t(),
          SdmapJavaArchive.ClassFile.call_site() | SdmapJavaArchive.ClassFile.argument()
        ) :: pos_integer() | nil
  def call_line(method, site) do
    case call_node(method, site) do
      %{"line" => line} when is_integer(line) and line > 0 -> line
      _ -> nil
    end
  end

  @doc """
  The `call` node of the method's `control_flow` that stands for a call
  site, or an argument of `t:SdmapJavaArchive.ClassFile.argument/0`, or
  `nil` (see `call_line/2`).
  """
  @spec call_node(
          Element.t(),
          SdmapJavaArchive.ClassFile.call_site() | SdmapJavaArchive.ClassFile.argument()
        ) :: map() | nil
  def call_node(method, %{call: call, occurrence: occurrence} = site) do
    lambda? = Map.get(site, :lambda, false)

    method
    |> calls_of(call)
    |> Enum.filter(&(Map.get(&1, "lambda", false) == lambda?))
    |> Enum.at(occurrence)
  end

  @doc """
  The source lines of the calls of a method (class and name, with or
  without descriptor, as the bytecode names it) in the code of `method`,
  as the `call` nodes of its `control_flow` have them, sorted.
  """
  @spec call_lines(Element.t(), {String.t(), String.t()} | {String.t(), String.t(), String.t()}) ::
          [pos_integer()]
  def call_lines(method, call) do
    for(%{"line" => line} <- calls_of(method, call), is_integer(line) and line > 0, do: line)
    |> Enum.uniq()
    |> Enum.sort()
  end

  @doc """
  The attributes of a link with the source lines of the calls it was
  found at (`lines`, sorted), if any is known.
  """
  @spec with_lines(map(), [pos_integer()]) :: map()
  def with_lines(attributes, []), do: Map.delete(attributes, "lines")

  def with_lines(attributes, lines),
    do: Map.put(attributes, "lines", lines |> Enum.uniq() |> Enum.sort())

  # The `call` nodes of the method's control flow that call a method as
  # the bytecode names it: by the class it is called on, which a node has
  # as `receiver` where the method is declared further up.
  defp calls_of(%Element{attributes: %{"control_flow" => %{"nodes" => nodes}}}, call)
       when is_list(nodes) do
    {class, name} = {elem(call, 0), elem(call, 1)}
    prefix = "#" <> name <> if(tuple_size(call) == 3, do: elem(call, 2), else: "(")

    Enum.filter(nodes, fn
      %{"kind" => "call", "method" => key} = node ->
        [owner, rest] = String.split(key, "#", parts: 2)
        (node["receiver"] || owner) == class and String.starts_with?("#" <> rest, prefix)

      _ ->
        false
    end)
  end

  defp calls_of(_method, _call), do: []

  @doc "The annotations of an element (class, method), as recorded by the `jar` analyzer."
  @spec annotations(Element.t()) :: [map()]
  def annotations(element), do: Map.get(element.attributes, "annotations", [])

  @doc """
  The annotations on `element` whose type is `type`, directly or through
  meta-annotations of the artifact's own annotation classes and of Spring's
  composed annotations. Each is returned as found on the element (for a
  meta-annotation: the annotation as declared on the annotation class, or,
  for Spring's own, without values).
  """
  @spec find(t(), [map()], String.t()) :: [map()]
  def find(java, annotations, type), do: find(java, annotations, type, %{})

  defp find(java, annotations, type, seen) do
    Enum.flat_map(annotations, fn a ->
      cond do
        a["type"] == type ->
          [a]

        Map.has_key?(seen, a["type"]) ->
          []

        class = java.types[a["type"]] ->
          find(java, annotations(class), type, Map.put(seen, a["type"], true))

        meta = @spring_meta[a["type"]] ->
          find(java, meta, type, Map.put(seen, a["type"], true))

        true ->
          []
      end
    end)
  end

  @doc "Whether `annotations` include `type`, directly or as a meta-annotation."
  @spec has?(t(), [map()], String.t()) :: boolean()
  def has?(java, annotations, type), do: find(java, annotations, type) != []

  @doc """
  The values of an annotation attribute as a list: arrays as they are, a
  single value as a one-element list, a missing attribute as `[]`.
  """
  @spec values(map(), String.t()) :: [term()]
  def values(annotation, name) do
    case get_in(annotation, ["values", name]) do
      nil -> []
      list when is_list(list) -> list
      value -> [value]
    end
  end

  @doc "The first value of an annotation attribute that is a non-empty string, or `nil`."
  @spec string(map(), String.t()) :: String.t() | nil
  def string(annotation, name) do
    Enum.find(values(annotation, name), &(is_binary(&1) and &1 != ""))
  end

  @doc """
  The `@Value` expressions of a class's fields and of its methods'
  parameters (such as a constructor's), without duplicates, in the
  order of the class.
  """
  @spec value_expressions(t(), SdmapSdk.Element.t()) :: [String.t()]
  def value_expressions(java, class) do
    value = "org.springframework.beans.factory.annotation.Value"
    fields = for f <- Map.get(class.attributes, "fields", []), do: f["annotations"] || []

    params =
      for m <- methods(java, class),
          annotations <- Map.get(m.attributes, "parameter_annotations", []),
          do: annotations

    for annotations <- fields ++ params,
        a <- find(java, annotations, value),
        text = string(a, "value"),
        text != nil,
        uniq: true,
        do: text
  end
end
