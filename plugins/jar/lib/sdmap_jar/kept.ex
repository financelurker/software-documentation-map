# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJar.Kept do
  @moduledoc """
  The code of a source that its code keeps to call it later through a
  library type: lambdas, method references to methods of the source, and
  objects of its classes.

  `handlers.get(key).accept(event)` names `Consumer.accept`, not the
  lambda that `handlers.put(key, this::first)` puts there, nor the
  `accept` of the `new Audit()` that `handlers.put(key, new Audit())`
  does. The control flows of the methods tell what a field of an object, or
  a static one, gets:

    * a write of the field stores it, or
    * a call that adds to the collection in the field (`add`, `put`, …)
      gets it as an argument;
    * in both, it may be in a collection that the JDK makes of its
      arguments (`Map.of("a", new Audit())`), and a parameter of the
      method stands for each one that a caller passes for it
      (`new Adapter(handler::on)`, the constant of an enum).

  A call on a field, or on what calls on it give (`get(key)`,
  `iterator().next()`), reaches what is there and implements the method it
  names, and so does one on the result of a method that returns the field
  or an object that it creates (`called/3`). What comes to the field
  another way (through a second object) is not followed.

  An object of a library may keep code of the source as well:
  `new Thread(this::work)`, `ThreadLocal.withInitial(() -> load())` or
  `changes.addPropertyChangeListener(new Audit())`. If it is in a field,
  that field has the code as `:held`: a call on the object may run it
  (`held/3`), and nothing tells which one does.

  The parameters that a method calls (`parameter_calls/3`) tell what a
  caller runs that passes an object there.
  """

  alias SdmapJavaArchive.{Descriptor, Hierarchy, Later}

  @typedoc """
  What is kept: a lambda by the name and descriptor of the interface
  method it implements, with its code, or an object by its class, and
  whether it is the value itself or an element of it, or the code that an
  object of a library holds.
  """
  @type entry ::
          {:lambda, String.t(), Hierarchy.ref()}
          | {:object, String.t(), :itself | :element}
          | {:held, Hierarchy.ref()}

  @typedoc """
  The entries in each field, by class and field name; what the methods
  return, by key: objects and fields; and the methods of library types (name and descriptor)
  that a method calls on its parameters, by key and index.
  """
  @type t :: %{
          fields: %{{String.t(), String.t()} => [entry()]},
          returns: %{String.t() => [entry() | {:field, {String.t(), String.t()}}]},
          parameters: %{{String.t(), non_neg_integer()} => [String.t()]}
        }

  @typedoc "Where a call is made: what is kept, the class, and the nodes of the method."
  @type place :: %{
          :kept => t(),
          :self => Hierarchy.ref(),
          :nodes => tuple(),
          :hierarchy => Hierarchy.t(),
          optional(atom()) => term()
        }

  @adders ~w(add addAll addFirst addLast offer push put putAll putIfAbsent set)
  # Calls by whose names an object of a library takes code to run it later.
  @registers ~r/^(add|bind|install|listen|on|register|set|subscribe|with)/
  @collections ~w(java.lang.Iterable java.util.Collection java.util.List java.util.Set
                  java.util.Queue java.util.Deque)
  # What code of a library calls on the elements of a collection to run them.
  @to_run ["run()V", "call()Ljava/lang/Object;", "get()Ljava/lang/Object;"]
  @max_depth 4

  @doc "What the methods of `classes` keep, return and call."
  @spec read([map()], Hierarchy.t()) :: t()
  def read(classes, hierarchy) do
    own = MapSet.new(classes, & &1.name)

    facts =
      for c <- classes,
          m <- c.methods,
          fact <- facts(c.name, m, hierarchy) ++ parameters(c.name, m, own),
          do: fact

    grouped = Enum.group_by(facts, &elem(&1, 0), &Tuple.delete_at(&1, 0))
    stores = by_key(grouped[:stores])

    passed =
      for {at, entry} <- grouped[:passed] || [],
          {field, how} <- stores[at] || [],
          entry <- as(entry, how, hierarchy),
          do: {field, entry}

    %{
      fields: by_key((grouped[:kept] || []) ++ passed),
      returns: by_key(grouped[:returns]),
      parameters: by_key(grouped[:calls])
    }
  end

  defp by_key(pairs) do
    (pairs || [])
    |> Enum.uniq()
    |> Enum.sort()
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
  end

  @doc """
  The kept code that a call of the method `ref` on the value `on` reaches,
  made at `place`, or one on the elements of `on`.
  """
  @spec called(place(), map() | nil, Hierarchy.ref(), :itself | :element) :: [Hierarchy.ref()]
  def called(place, on, ref, how \\ :itself) do
    for entry <- entries(on, place, how, @max_depth),
        target <- target(entry, ref, place),
        uniq: true,
        do: target
  end

  @doc """
  The code that a call of a library on the value `on` may run, as the
  object in it holds it, or as the class of the object overrides what the
  library calls (`as` is the type that declares the method called).
  """
  @spec held(place(), map() | nil, String.t()) :: [Hierarchy.ref()]
  def held(place, on, as) do
    for entry <- entries(on, place, :itself, @max_depth),
        target <- held_code(entry, as, place.hierarchy),
        uniq: true,
        do: target
  end

  defp held_code({:held, target}, _as, _hierarchy), do: [target]

  # What a library calls on an object of a class that extends its own: the
  # methods that are there to be overridden, and `run`.
  defp held_code({:object, class, :itself}, as, hierarchy) do
    for {_, name, _} = target <- Hierarchy.handed(hierarchy, class, as),
        name == "run" or Hierarchy.protected?(hierarchy, target),
        do: target
  end

  defp held_code(_entry, _as, _hierarchy), do: []

  @doc """
  The code in `value`, a field or a collection, that a call gets as a
  parameter of the library type `as`: the lambdas and objects there, and of
  a collection only its elements that are there to be run.
  """
  @spec given(place(), map() | nil, String.t()) :: [Hierarchy.ref()]
  def given(place, value, as) do
    how = if as in @collections, do: :element, else: :itself
    ctx = Map.put_new(place, :lambdas, [])
    local = if how == :element, do: elements(value, ctx, @max_depth), else: []

    for entry <- entries(value, place, how, @max_depth) ++ local,
        target <- given_code(entry, as, place.hierarchy),
        uniq: true,
        do: target
  end

  defp given_code({:lambda, _signature, target}, _as, _hierarchy), do: [target]

  defp given_code({:object, class, :itself}, as, hierarchy),
    do: Hierarchy.handed(hierarchy, class, as)

  defp given_code({:object, class, :element}, _as, hierarchy),
    do: Enum.flat_map(@to_run, &method(hierarchy, class, &1))

  defp given_code({:held, _target}, _as, _hierarchy), do: []

  # The objects that a method puts into a collection of its own.
  defp elements(%{"node" => i} = value, ctx, depth)
       when depth > 0 and i < tuple_size(ctx.nodes) do
    added =
      for %{"on" => ^value, "method" => key, "from" => from} <- Tuple.to_list(ctx.nodes),
          name(key) in @adders,
          given <- from,
          entry <- made(given, ctx, depth - 1),
          do: element(entry)

    added ++ made_elements(elem(ctx.nodes, i), ctx, depth)
  end

  defp elements(_value, _ctx, _depth), do: []

  # `Stream.of("a").map(Job::new).toList()` and `List.of(new Job())`.
  defp made_elements(%{"method" => "java.util.stream." <> _, "on" => on} = node, ctx, depth) do
    new =
      for %{"node" => i} <- List.wrap(node["from"]),
          %{"constructor" => true, "method" => key} <- [elem(ctx.nodes, i)],
          do: {:object, class(key), :element}

    if new == [], do: elements(on, ctx, depth - 1), else: new
  end

  defp made_elements(%{"method" => "java.util." <> _, "from" => from} = node, ctx, depth)
       when not is_map_key(node, "on"),
       do: from |> Enum.flat_map(&made(&1, ctx, depth - 1)) |> Enum.map(&element/1)

  defp made_elements(_node, _ctx, _depth), do: []

  @doc "Whether the code of a method is not in the source."
  @spec outside?(Hierarchy.t(), Hierarchy.ref()) :: boolean()
  def outside?(hierarchy, ref) do
    case Hierarchy.resolve(hierarchy, ref) do
      {:ok, target} -> Hierarchy.inherited(hierarchy, target) != nil
      {:ambiguous, _candidates} -> false
      _ -> true
    end
  end

  @doc """
  The methods of library types, by name and descriptor, that the method
  `key` calls on its parameter `index`.
  """
  @spec parameter_calls(t(), String.t(), non_neg_integer()) :: [String.t()]
  def parameter_calls(kept, key, index), do: Map.get(kept.parameters, {key, index}, [])

  @doc "The method of an object of `class` that has the name and descriptor, if the source has its code."
  @spec method(Hierarchy.t(), String.t(), String.t()) :: [Hierarchy.ref()]
  def method(hierarchy, class, signature) do
    [name, rest] = String.split(signature, "(", parts: 2)

    with {:ok, target} <- Hierarchy.resolve(hierarchy, {class, name, "(" <> rest}),
         nil <- Hierarchy.inherited(hierarchy, target) do
      [target]
    else
      _ -> []
    end
  end

  defp target({:lambda, signature, target}, {_, name, descriptor}, _place),
    do: if(signature == name <> descriptor, do: [target], else: [])

  defp target({:held, _target}, _ref, _place), do: []

  defp target({:object, class, _how}, {_, name, descriptor}, place),
    do: method(place.hierarchy, class, name <> descriptor)

  # What a value may be, or hold: a field, what a method of the source
  # returns, or, of its elements, what other calls on such a value give.
  defp entries(%{"field" => field, "of" => %{"this" => true}}, place, how, _depth),
    do: in_field(place.kept, {elem(place.self, 0), field}, how)

  defp entries(%{"static" => field}, place, how, _depth),
    do: in_field(place.kept, static(field), how)

  # A field of another object: its read names the class.
  defp entries(%{"field" => field}, place, how, _depth) do
    for %{"kind" => "read", "field" => ^field, "class" => class} <- Tuple.to_list(place.nodes),
        entry <- in_field(place.kept, {class, field}, how),
        uniq: true,
        do: entry
  end

  # What an array in a field holds.
  defp entries(%{"computed" => values}, place, _how, depth) when depth > 0,
    do: Enum.flat_map(values, &entries(&1, place, :element, depth - 1))

  defp entries(%{"node" => i}, %{nodes: nodes} = place, how, depth)
       when depth > 0 and i < tuple_size(nodes) do
    case elem(nodes, i) do
      %{"kind" => "call", "method" => key} = call when not is_map_key(call, "lambda") ->
        case place.kept.returns[key] do
          nil -> entries(call["on"], place, :element, depth - 1)
          returned -> Enum.flat_map(returned, &returned(&1, place.kept, how))
        end

      _ ->
        []
    end
  end

  defp entries(_value, _place, _how, _depth), do: []

  defp returned({:field, field}, kept, how), do: in_field(kept, field, how)
  defp returned(entry, _kept, how), do: if(how?(entry, how), do: [entry], else: [])

  defp in_field(kept, field, how),
    do: kept.fields |> Map.get(field, []) |> Enum.filter(&how?(&1, how))

  # A call on a collection reaches none of its elements.
  defp how?({:object, _class, how}, asked), do: how == asked
  defp how?(_lambda, _asked), do: true

  # What the nodes of a method tell: what a field keeps, a parameter that
  # the method stores in a field, what it passes to a method, what it
  # returns, and what it calls on a parameter.
  defp facts(class, %{control_flow: %{"nodes" => nodes} = flow} = method, hierarchy) do
    lambdas =
      for {{c, n, d} = code, {_, name, descriptor}} <- method.lambdas,
          {:ok, target} <- [Hierarchy.resolve(hierarchy, code)],
          do: {"#{c}##{n}#{d}", {:lambda, name <> descriptor, target}}

    own = "#{class}##{method.name}#{method.descriptor}"

    ctx = %{
      nodes: List.to_tuple(nodes),
      class: class,
      own: own,
      lambdas: lambdas,
      hierarchy: hierarchy
    }

    static = for w <- flow["static_writes"] || [], do: Map.put(w, "kind", "write")
    Enum.flat_map(nodes ++ static, &fact(&1, ctx))
  end

  defp facts(_class, _method, _hierarchy), do: []

  defp fact(%{"kind" => "write", "class" => class, "field" => field, "value" => value}, ctx),
    do: stored(value, {class, field}, ctx)

  # A lambda that a method returns runs, for the map, where it is made.
  defp fact(%{"kind" => "return", "value" => value}, ctx) do
    for(field when field != nil <- [field(value, ctx)], do: {:returns, ctx.own, {:field, field}}) ++
      for {:object, _, _} = entry <- made(value, ctx, @max_depth), do: {:returns, ctx.own, entry}
  end

  defp fact(%{"method" => key, "from" => from} = node, ctx)
       when is_binary(key) and is_list(from) and not is_map_key(node, "lambda") do
    field = base(node["on"], ctx, @max_depth)

    if field != nil and (name(key) in @adders or name(key) =~ @registers) do
      given_to(field, node, ctx)
    else
      passed(node, ctx)
    end
  end

  defp fact(_node, _ctx), do: []

  # What a call adds to the collection in a field, or registers with the
  # object of a library there.
  defp given_to(field, %{"method" => key, "from" => from} = node, ctx) do
    cond do
      name(key) in @adders ->
        for fact <- Enum.flat_map(from, &stored(&1, field, ctx)), do: added(fact)

      library?(key, ctx) ->
        for {value, type} <- typed(node), fact <- registered(value, type, field, ctx), do: fact

      true ->
        passed(node, ctx)
    end
  end

  defp passed(%{"method" => key, "from" => from}, ctx) do
    for {value, n} <- Enum.with_index(from),
        entry <- made(value, ctx, @max_depth),
        do: {:passed, {key, n}, entry}
  end

  defp registered(%{"parameter" => n}, type, field, ctx),
    do: [{:stores, {ctx.own, n}, {field, {:held, type}}}]

  defp registered(value, type, field, ctx) do
    for entry <- made(value, ctx, @max_depth),
        held <- as(entry, {:held, type}, ctx.hierarchy),
        do: {:kept, field, held}
  end

  # A kept entry as a field has it: an element of it, or the code that the
  # object in it holds, which it got as a parameter of a type.
  defp as(entry, :itself, _hierarchy), do: [entry]
  defp as(entry, :element, _hierarchy), do: [element(entry)]
  defp as({:lambda, _signature, target}, {:held, _type}, _hierarchy), do: [{:held, target}]

  defp as({:object, class, :itself}, {:held, type}, hierarchy),
    do: for(target <- Hierarchy.handed(hierarchy, class, type), do: {:held, target})

  defp as(_entry, {:held, _type}, _hierarchy), do: []

  # The arguments of a call with the types of the parameters.
  defp typed(%{"method" => key, "from" => from}) do
    [_class, rest] = String.split(key, "(", parts: 2)

    case Descriptor.method("(" <> rest) do
      {:ok, {types, _returns}} -> Enum.zip(from, types)
      :error -> []
    end
  end

  # A call on the field, or on a collection in the collection of the field:
  # `lists.computeIfAbsent(key, k -> new ArrayList<>()).add(task)`.
  defp base(%{"node" => i}, ctx, depth) when depth > 0 and i < tuple_size(ctx.nodes) do
    case elem(ctx.nodes, i) do
      %{"kind" => "call", "method" => "java.util." <> _, "on" => on} -> base(on, ctx, depth - 1)
      _ -> nil
    end
  end

  defp base(value, ctx, _depth), do: field(value, ctx)

  defp library?(key, ctx) do
    [class, rest] = String.split(key, "#", parts: 2)
    [name, args] = String.split(rest, "(", parts: 2)
    outside?(ctx.hierarchy, {class, name, "(" <> args})
  end

  defp class(key), do: key |> String.split("#") |> hd()
  defp name(key), do: key |> String.split(["#", "("]) |> Enum.at(1)

  # The field that a value is: one of `this`, or a static one.
  defp field(%{"field" => field, "of" => %{"this" => true}}, ctx), do: {ctx.class, field}
  defp field(%{"static" => field}, _ctx), do: static(field)
  defp field(_value, _ctx), do: nil

  defp static(field), do: field |> String.split("#", parts: 2) |> List.to_tuple()

  # What a method calls on its parameters. A call through a type of the
  # source is a call of its method already.
  defp parameters(class, %{control_flow: %{"nodes" => nodes}} = method, own) do
    for %{"kind" => "call", "method" => key, "on" => %{"parameter" => n}} <- nodes,
        [type, signature] = String.split(key, "#", parts: 2),
        type not in own,
        do: {:calls, {"#{class}##{method.name}#{method.descriptor}", n}, signature}
  end

  defp parameters(_class, _method, _own), do: []

  defp added({:kept, field, entry}), do: {:kept, field, element(entry)}
  defp added({:stores, at, {field, _how}}), do: {:stores, at, {field, :element}}

  defp stored(%{"parameter" => n}, field, ctx), do: [{:stores, {ctx.own, n}, {field, :itself}}]

  defp stored(value, field, ctx),
    do: for(entry <- made(value, ctx, @max_depth), do: {:kept, field, entry})

  # The lambdas and objects that a value is, or holds as a collection that
  # the JDK makes of its arguments.
  defp made(%{"one_of" => values}, ctx, depth), do: Enum.flat_map(values, &made(&1, ctx, depth))
  defp made(%{"computed" => values}, ctx, depth), do: Enum.flat_map(values, &made(&1, ctx, depth))

  defp made(%{"node" => i}, ctx, depth) when depth > 0 and i < tuple_size(ctx.nodes) do
    case elem(ctx.nodes, i) do
      %{"lambda" => true, "method" => key} ->
        for {^key, lambda} <- ctx.lambdas, do: lambda

      %{"method" => "java.util." <> _ = key, "from" => from} = node
      when not is_map_key(node, "on") ->
        if Later.keeper(key),
          do: holding(node, ctx, depth),
          else: from |> Enum.flat_map(&made(&1, ctx, depth - 1)) |> Enum.map(&element/1)

      %{"kind" => "create", "class" => class} = node ->
        [{:object, class, :itself} | holding(node, ctx, depth)]

      %{"kind" => "call"} = node ->
        holding(node, ctx, depth)

      _ ->
        []
    end
  end

  defp made(_value, _ctx, _depth), do: []

  # The code that an object of a library holds, which a constructor, a
  # static method (`ThreadLocal.withInitial(λ)`) or a method of a lambda
  # (`first.andThen(second)`) makes with it. A collection runs nothing.
  defp holding(%{"method" => key, "from" => [_ | _]} = node, ctx, depth) when is_binary(key) do
    on = if node["on"], do: made(node["on"], ctx, depth - 1), else: []

    if (node["on"] == nil or on != []) and not collection?(key) and library?(key, ctx) do
      given = for {value, type} <- typed(node), do: {made(value, ctx, depth - 1), type}

      for {entries, type} <- [{on, class(key)} | given],
          entry <- entries,
          held <- as(entry, {:held, type}, ctx.hierarchy),
          do: held
    else
      []
    end
  end

  defp holding(_node, _ctx, _depth), do: []

  defp collection?(key),
    do:
      class(key) =~
        ~r/^java\.util\.(concurrent\.)?[A-Za-z]*(Collections?|Deque|List|Map|Queue|Set)$/

  defp element({:object, class, _how}), do: {:object, class, :element}
  defp element(lambda), do: lambda
end
