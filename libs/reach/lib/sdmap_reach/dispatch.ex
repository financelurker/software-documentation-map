# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapReach.Dispatch do
  @moduledoc """
  What a dispatched call (a `call` node with `dispatch: true`) may run:
  for each class of the map that the object may be of, the method that
  runs for it. Activities and sequences take the branches of a call from
  here, so that they show the same ones.

  The object of a call is of the call's `receiver` (or, without one, of
  the class of the method it resolves to) or of a class below it. Each
  such class that may have objects (no interface, not abstract) runs the
  nearest method with code that it declares or inherits among the method
  and those that override or implement it (see
  `implementations/2`). A lambda or method reference that
  implements the method is a target of its own, with no class.

  Where the map shows which object of the caller the call is made on, two
  facts narrow the classes. The object comes from a field of `this`, from
  a getter of `this` or another method of `this` that is an injection
  point, or from calls of methods outside the map that start there
  (`ports.iterator().next()`, `provider.getObject()`, `map.get(key)`,
  `list.stream().filter(…).findFirst().orElseThrow()`), as the call's `on`
  and the `on` and `from` of those calls tell; an argument counts unless
  its type cannot hold the object. Where one of several values is used
  (`one_of`), all of them must be known.

    * **Beans.** If the `injects` link of the object's class (or, for a
      method of a super class, of the classes below it) names the beans
      at that field or method (`points`), the call runs for exactly
      those: their classes, or the function of a lambda that is a bean.
      A point without `beans` narrows nothing. Without a point, if the
      class gets the field's type injected, the field holds beans: only
      classes that a `component` represents, and no lambdas. A narrowing
      that leaves no target does not apply. A bean that represents several
      classes, as the bean of a Spring Data repository represents its
      interface and the classes with the code of its fragments, runs the
      methods of each of them: those classes count wherever the interface
      does.
    * **Type arguments.** If the field's generic type gives the receiver
      type arguments (`Converter<String, Integer>`), a class that
      implements or extends the receiver with other ones is left out.
      Type variables and wildcards narrow nothing.

  Where the map shows every place that may make the object (`new PortA()`,
  a lambda, also through a branch, a method that returns it, a private or
  final field without annotations, or a field that names its `objects`),
  the call runs for those classes
  and lambdas alone, before the facts above. A parameter of a private
  method, or of a constructor of a class that is no bean, is what all its
  callers pass, if the map shows them all, and one that a method returns
  what its caller passes; what a call takes out of a collection that only
  code in sight fills is one of its `objects`.

  In the body of a lambda, a call whose object the map does not place is
  narrowed by the field read on the line that creates the lambda, before
  it (`strategies.get(key)` in
  `Optional.ofNullable(strategies.get(key)).map(s -> s.run(in))`): the
  lambda's parameter usually comes from there.

  A call on no field and no known receiver, in a method that creates
  lambdas that implement the called method itself, is made on one of
  them: its targets are those lambdas alone.

  A call on `this` (a call node with `this: true`) is made on an object
  of the caller's class, or of the class given as `this` when the caller
  runs for an object of that class (see `variants/1`): no lambda.

  Everything is a pure function of the elements and links; targets are
  sorted by the key of their class (a lambda's: where it is), then
  of their method.
  """

  alias SdmapSdk.Element

  # A method or constructor with more callers is not followed.
  @max_callers 16

  @typedoc "The index of a map that `targets/5` needs."
  @type t :: %{
          by_id: %{String.t() => Element.t()},
          classes: %{String.t() => Element.t()},
          children: %{String.t() => [String.t()]},
          beans: MapSet.t(String.t()),
          together: %{String.t() => [String.t()]},
          injects: MapSet.t({String.t(), String.t()}),
          points: %{{String.t(), String.t(), String.t()} => [String.t()] | nil},
          functions: %{String.t() => Element.t()},
          implementations: %{String.t() => [Element.t()]},
          called: %{String.t() => called()},
          places: %{{String.t(), String.t(), map()} => group()},
          groups: %{group() => [{String.t() | nil, String.t()}]},
          created: %{String.t() => {String.t(), non_neg_integer()}},
          written: %{{String.t(), String.t()} => [{String.t(), map() | nil}]},
          passed: %{String.t() => [{String.t(), non_neg_integer()}]},
          cut: MapSet.t(String.t()),
          growing: %{{String.t(), String.t()} => [String.t()]}
        }

  # What the calls of a method share: the lambdas among its implementations
  # with their keys, the other ones with code by the key of their class, and
  # whether there is one implementation alone, which is no lambda.
  @typep called :: %{
           lambdas: [Element.t()],
           keys: MapSet.t(String.t()),
           owners: %{String.t() => Element.t()},
           one?: boolean()
         }

  # Places in the code whose calls run the same share the number of their
  # targets; 0 is no target. The targets are kept as the key of the class and
  # the id of the method, so that a copy of the index holds no element once
  # for each group.
  @typep group :: non_neg_integer()

  @typedoc "A target: the class of the object (nil for a lambda) and the method that runs."
  @type target :: {Element.t() | nil, Element.t()}

  # The links along which code is entered from outside.
  @entries ["exposes", "listens", "handles"]

  # Nodes that end the evaluation of the call's receiver, walking back.
  @boundaries ["decision", "merge", "return", "throw", "initial"]

  @doc """
  The index of the elements and links, with the implementations of
  `implementations/2`.
  """
  @spec index([Element.t()], [SdmapSdk.Link.t()], %{String.t() => [Element.t()]}) :: t()
  def index(elements, links, implementations) do
    by_id = Map.new(elements, &{&1.id, &1})
    classes = by_key(elements, "unit")

    children = children(classes, by_id, links)

    represented =
      for l <- links,
          l.type == "represents",
          match?(%Element{type: "component"}, by_id[l.from]),
          match?(%Element{type: "unit"}, by_id[l.to]),
          do: {l.from, l.to}

    beans = MapSet.new(represented, &elem(&1, 1))

    # The other classes that the bean of each class represents, sorted.
    together =
      for {_bean, [_, _ | _] = ids} <- Enum.group_by(represented, &elem(&1, 0), &elem(&1, 1)),
          keys = ids |> Enum.map(&by_id[&1].key) |> Enum.sort(),
          key <- keys,
          into: %{},
          do: {key, keys -- [key]}

    injects = for l <- links, l.type == "injects", into: MapSet.new(), do: {l.from, l.to}

    points =
      for %{type: "injects", from: from, attributes: %{"points" => points}} <- links,
          %{} = point <- List.wrap(points),
          kind <- ["field", "method"],
          is_binary(point[kind]),
          into: %{},
          do: {{from, kind, point[kind]}, point["beans"]}

    functions = by_key(elements, "function")

    index = %{
      by_id: by_id,
      classes: classes,
      children: children,
      beans: beans,
      together: together,
      injects: injects,
      points: points,
      functions: functions,
      implementations: implementations,
      places: %{},
      groups: %{},
      created: created(functions),
      written: written(functions),
      passed: passed(functions, links, by_id, beans),
      cut: cut(functions),
      growing: %{}
    }

    index |> with_called() |> placed()
  end

  @doc false
  # The index without its elements, for `unpack/2`: small, and as small when
  # it is copied.
  @spec pack(t()) :: map()
  def pack(index) do
    index
    |> Map.drop([:by_id, :classes, :functions, :called])
    |> Map.update!(:implementations, fn all ->
      Map.new(all, fn {id, methods} -> {id, Enum.map(methods, & &1.id)} end)
    end)
  end

  @doc false
  @spec unpack(map(), [Element.t()]) :: t()
  def unpack(packed, elements) do
    by_id = Map.new(elements, &{&1.id, &1})

    packed
    |> Map.merge(%{
      by_id: by_id,
      classes: by_key(elements, "unit"),
      functions: by_key(elements, "function"),
      implementations: implementations_in(packed, by_id)
    })
    |> with_called()
  end

  @doc false
  @spec implementations_in(map(), %{String.t() => Element.t()}) :: %{String.t() => [Element.t()]}
  def implementations_in(packed, by_id),
    do: Map.new(packed.implementations, fn {id, ids} -> {id, Enum.map(ids, &by_id[&1])} end)

  defp by_key(elements, type),
    do: for(%Element{type: ^type} = e <- elements, into: %{}, do: {e.key, e})

  defp with_called(index) do
    called =
      Map.new(index.implementations, fn {id, methods} -> {id, called_as(index, methods)} end)

    Map.put(index, :called, called)
  end

  defp called_as(index, implementations) do
    {lambdas, methods} = Enum.split_with(implementations, &lambda?/1)

    %{
      lambdas: lambdas,
      keys: MapSet.new(lambdas, & &1.key),
      owners: for(m <- methods, code?(m), into: %{}, do: {owner_key(index, m), m}),
      one?: match?([_], implementations) and lambdas == []
    }
  end

  defp called_of(index, target),
    do: index.called[target.id] || called_as(index, [target])

  # The index with the targets of every place that makes a dispatched call.
  # Places that ask the same (such as all calls of an interface on an object
  # that the map does not place) get one list, built once.
  defp placed(index) do
    {places, found} =
      for {_id, %Element{type: "function"} = caller} <- index.by_id,
          %{"kind" => "call", "dispatch" => true, "method" => key} = node <-
            flow_nodes(caller.attributes),
          %Element{} = target <- [index.functions[key]],
          reduce: {%{}, nothing_found()} do
        {places, found} ->
          {group, found} = settle(index, target, node, caller, nil, found)
          {Map.put(places, {caller.id, target.id, node}, group), found}
      end

    %{index | places: places, groups: found.groups}
  end

  # The groups of targets found so far, by number and by what was asked, and
  # the classes above and below each receiver.
  defp nothing_found, do: %{groups: %{0 => []}, numbers: %{}, related: %{}}

  # The group for a question, from `fun` where it is new.
  defp group(found, question, fun) do
    case found.numbers do
      %{^question => group} ->
        {group, found}

      numbers ->
        targets = for {class, m} <- fun.(), do: {class && class.key, m.id}
        group = if targets == [], do: 0, else: map_size(found.groups)

        {group,
         %{
           found
           | numbers: Map.put(numbers, question, group),
             groups: Map.put(found.groups, group, targets)
         }}
    end
  end

  # What the code writes to each field: the key of the method, and the value.
  defp written(functions) do
    for {key, m} <- functions,
        %{"kind" => "write", "class" => class, "field" => name} = n <- flow_nodes(m.attributes) do
      {{class, name}, {key, n["value"]}}
    end
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
  end

  # The calls of each private method and constructor that has parameters:
  # the key of the caller and the position of the node in its flow; none
  # unless each caller (`calls` links) shows its calls there and hands over
  # the arguments itself.
  defp passed(functions, links, by_id, beans) do
    own = for {key, m} <- functions, own_parameters?(m, beans), into: %{}, do: {m.id, key}

    callers =
      for %{type: "calls", from: from, to: to} when is_map_key(own, to) <- links, reduce: %{} do
        acc -> Map.update(acc, to, [from], &[from | &1])
      end

    for {id, from} <- callers,
        length(from) <= @max_callers,
        key = own[id],
        found = Enum.map(from, &calls_of(by_id[&1], key)),
        [] not in found,
        found = Enum.concat(found),
        not Enum.any?(found, &match?({_, :reference}, &1)),
        into: %{},
        do: {key, found}
  end

  defp calls_of(%Element{key: caller, attributes: a}, key) do
    for {%{"method" => ^key} = n, i} <- Enum.with_index(flow_nodes(a)),
        do: {caller, if(is_map_key(n, "lambda"), do: :reference, else: i)}
  end

  defp calls_of(nil, _key), do: []

  # Whether only code calls the method, and never one that overrides it.
  defp own_parameters?(%Element{key: key, parent: class, attributes: a}, beans) do
    a["annotations"] in [nil, []] and not String.contains?(key, "()") and
      if a["kind"] == "constructor",
        do: not MapSet.member?(beans, class),
        else: "private" in (a["access"] || [])
  end

  # The outermost classes with a method whose flow is not whole.
  defp cut(functions) do
    for {key, %Element{attributes: %{"control_flow" => %{"truncated" => true}}}} <- functions,
        into: MapSet.new(),
        do: key |> String.split("#") |> hd() |> outermost()
  end

  defp outermost(class), do: class |> String.split("$") |> hd()

  # Where each lambda body is created: the method first by key, and the
  # position of the lambda node in its flow.
  defp created(functions) do
    for {creator, m} <- Enum.sort_by(functions, &elem(&1, 0)),
        nodes = flow_nodes(m.attributes),
        Enum.any?(nodes, &is_map_key(&1, "lambda")),
        {%{"kind" => "call", "lambda" => true, "method" => key}, i} <- Enum.with_index(nodes),
        is_map_key(functions, key) and lambda?(functions[key]),
        reduce: %{} do
      acc -> Map.put_new(acc, key, {creator, i})
    end
  end

  @doc """
  The targets of a dispatched call `node` of method `target`, made in the
  control flow of `caller`, for an object of class `this` if given (see
  the module documentation); empty if the map knows none.
  """
  @spec targets(t(), Element.t(), map(), Element.t() | nil, Element.t() | nil) :: [target()]
  def targets(index, %Element{} = target, node, caller, this \\ nil) do
    case this == nil and caller != nil and index.places[{caller.id, target.id, node}] do
      group when is_integer(group) ->
        elements(index, index.groups[group])

      _ ->
        {group, found} = settle(index, target, node, caller, this, nothing_found())
        elements(index, found.groups[group])
    end
  end

  defp elements(index, targets),
    do: for({class, id} <- targets, do: {class && index.classes[class], index.by_id[id]})

  defp settle(index, target, node, caller, this, found) do
    called = called_of(index, target)

    case this_class(index, node, caller, this) do
      nil -> by_receiver(index, {target, called}, node, caller, this, found)
      key -> all(index, {target, %{called | lambdas: []}}, node, key, {false, nil}, found)
    end
  end

  defp by_receiver(index, {target, _} = called, node, caller, this, found) do
    receiver = node["receiver"] || owner_key(index, target)
    class = this_class(index, %{"this" => true}, caller, this)

    with {0, found} <- made_targets(index, called, node, caller, found),
         do: by_origin(index, called, node, caller, {class, receiver}, found)
  end

  defp by_origin(index, {_, %{lambdas: lambdas}} = called, node, caller, {class, receiver}, found) do
    {related, found} = related(index, receiver, found)
    refs = origins(index, node, caller, class, related, lambdas)
    points = for ref <- List.wrap(refs), ref != :unknown, do: point(index, class, ref)
    field = origin_field(index, refs, {class, caller}, receiver)
    args = field && type_arguments(field, receiver)
    all = &all(index, called, node, receiver, {&1, args}, &2)

    with {0, found} <- narrowed(index, called, points, {caller, field, receiver}, all, found),
         {0, found} <- local(called, node, caller, {refs, field}, found) do
      all.(false, found)
    end
  end

  # The classes above and below the receiver, with itself.
  defp related(index, receiver, found) do
    case found.related do
      %{^receiver => related} ->
        {related, found}

      known ->
        related = MapSet.new(descendants(index, receiver) ++ ancestors(index, receiver))
        {related, %{found | related: Map.put(known, receiver, related)}}
    end
  end

  # The targets for the classes and lambdas that the object of the call can
  # be, where the map shows each place that makes it and knows what each
  # runs; else none.
  defp made_targets(_index, _called, _node, nil, found), do: {0, found}
  # One method with code runs whatever the object is.
  defp made_targets(_index, {_, %{one?: true}}, _node, _caller, found), do: {0, found}

  defp made_targets(index, called, node, caller, found) do
    {caller, value} = object(index, node, caller)

    with [_ | _] = keys <- made(index, caller, value, 0),
         keys = Enum.uniq(keys),
         {group, found} = exactly(index, called, keys, found),
         true <- length(found.groups[group]) == length(keys) do
      {group, found}
    else
      _ -> {0, found}
    end
  end

  defp origin_field(index, [{"field", name}], {class, _caller}, receiver),
    do: declared(index, class, name, receiver)

  defp origin_field(index, :unknown, {_class, caller}, receiver),
    do: creation_field(index, caller, receiver)

  defp origin_field(_index, _refs, _where, _receiver), do: nil

  # The targets where the injection points or the injected field narrow
  # the call; none where they do not or where nothing would be left.
  defp narrowed(index, called, points, {caller, field, receiver}, all, found) do
    cond do
      points != [] and Enum.all?(points, &is_list/1) ->
        exactly(index, called, Enum.concat(points), found)

      :unknown not in points and field != nil and injected?(index, caller, field, receiver) ->
        all.(true, found)

      true ->
        {0, found}
    end
  end

  # The lambdas made in the calling method, where nothing says where the
  # object comes from.
  defp local({target, called}, node, caller, {:unknown, nil}, found) do
    lambdas = called.lambdas |> local_lambdas(node, caller) |> Enum.sort_by(& &1.key)

    group(found, {:local, target.id, Enum.map(lambdas, & &1.key)}, fn ->
      for m <- lambdas, do: {nil, m}
    end)
  end

  defp local(_called, _node, _caller, _origin, found), do: {0, found}

  # The targets for the beans of an injection point.
  defp exactly(index, {target, called}, keys, found),
    do: group(found, {:exactly, target.id, keys}, fn -> exact_targets(index, called, keys) end)

  # For the key of a class the method it runs, for the key of a function
  # that implements the method (a lambda that is a bean) that function.
  defp exact_targets(index, called, keys) do
    for key <- Enum.uniq(keys),
        target <- [exact(index, key, called)],
        target != nil do
      target
    end
    |> Enum.sort_by(fn {c, m} -> {if(c, do: c.key, else: owner_key(index, m)), m.key} end)
  end

  defp exact(index, key, %{owners: owners, keys: lambdas}) do
    case index.classes[key] do
      %Element{} ->
        Enum.find_value(with_together(index, [key]), &run(index, &1, owners))

      nil ->
        if MapSet.member?(lambdas, key), do: {nil, index.functions[key]}
    end
  end

  # A class with the method among `owners` that its objects run, if any.
  defp run(index, key, owners) do
    with %Element{} = m <- nearest(index, key, owners), do: {index.classes[key], m}
  end

  @doc false
  # The method that the call of `target` runs for each of `keys`, of classes
  # and lambdas; none unless every one of them runs one.
  @spec run_for(t(), Element.t(), [String.t()]) :: [{String.t(), Element.t()}]
  def run_for(index, %Element{} = target, keys) do
    called = called_of(index, target)
    found = for key <- keys, {_class, m} <- [exact(index, key, called)], do: {key, m}
    if length(found) == length(keys), do: found, else: []
  end

  # The class of the object of a call on `this`: `this`, else the
  # caller's class.
  defp this_class(_index, %{"this" => true}, _caller, %Element{key: key}), do: key

  defp this_class(index, %{"this" => true}, %Element{} = caller, nil) do
    case index.by_id[caller.parent] do
      %Element{type: "unit", key: key} -> key
      _ -> nil
    end
  end

  defp this_class(_index, _node, _caller, _this), do: nil

  @doc """
  For each method with code whose control flow makes a dispatched call
  on `this`: the classes below its own that run it (inherit it) and for
  which such a call has other targets than for the method's own class,
  sorted by key. Outputs show what the method runs for an object of each.
  """
  @spec variants(t()) :: %{String.t() => [Element.t()]}
  def variants(index) do
    for {_, %Element{type: "function"} = m} <- index.by_id,
        calls = this_calls(m, index.functions),
        calls != [],
        classes = variant_classes(index, m, calls),
        classes != [],
        into: %{},
        do: {m.id, classes}
  end

  defp this_calls(m, methods) do
    for %{"kind" => "call", "dispatch" => true, "this" => true} = n <- flow_nodes(m.attributes),
        target = methods[n["method"]],
        target != nil,
        do: {target, n}
  end

  defp variant_classes(index, m, calls) do
    own = owner_key(index, m)
    %{owners: owners} = called_of(index, m)
    calls = for {target, n} <- calls, do: {target, n, targets(index, target, n, m)}

    for key <- index |> descendants(own) |> Enum.sort(),
        class = index.classes[key],
        instantiable?(class),
        nearest(index, key, owners) == m,
        Enum.any?(calls, fn {target, n, own} ->
          targets(index, target, n, m, class) != own
        end),
        do: class
  end

  # The targets for an object of the receiver or of a class below it.
  defp all(index, {target, called}, node, receiver, {beans?, args}, found) do
    lambdas = if beans? or node["receiver"] != nil, do: [], else: called.lambdas

    group(found, {:all, target.id, receiver, lambdas != [], beans?, args}, fn ->
      classes =
        for key <- with_together(index, [receiver | descendants(index, receiver)]),
            class = index.classes[key],
            possible?(index, class, beans?, receiver, args),
            m = nearest(index, class.key, called.owners),
            m != nil,
            do: {class, m}

      Enum.sort_by(classes ++ for(m <- lambdas, do: {nil, m}), fn {c, m} ->
        {if(c, do: c.key, else: owner_key(index, m)), m.key}
      end)
    end)
  end

  # The classes and those that their beans represent besides them, each
  # once.
  defp with_together(index, keys),
    do: Enum.uniq(keys ++ Enum.flat_map(keys, &Map.get(index.together, &1, [])))

  # ---- Calls of a method ----

  @doc """
  The methods that each dispatched call of a method may reach, by the ids
  of the calling and the called method (the `from` and `to` of the
  `calls` link, which stands for every place where the one calls the
  other): the ids of the methods that `targets/5` gives for these places
  together, sorted. What follows calls without drawing the code (queries,
  the effects behind a call) takes the methods from here, so that it
  reaches what the drawn code shows.

  A call is left out where that cannot be told: the caller has no control
  flow in the map or a truncated one, none of its nodes makes the call,
  or a place has no target.
  """
  @spec reached(t(), [Element.t()]) :: %{{String.t(), String.t()} => [String.t()]}
  def reached(index, elements) do
    calls =
      for %Element{type: "function", attributes: %{"control_flow" => %{"nodes" => nodes} = flow}} =
            caller <- elements,
          flow["truncated"] != true,
          {to, groups} <- places(index, caller, nodes),
          0 not in groups,
          do: {{caller.id, to}, groups |> Enum.uniq() |> Enum.sort()}

    ids =
      for groups <- calls |> Enum.map(&elem(&1, 1)) |> Enum.uniq(), into: %{} do
        targets = Enum.flat_map(groups, &index.groups[&1])
        {groups, targets |> Enum.map(&elem(&1, 1)) |> Enum.uniq() |> Enum.sort()}
      end

    Map.new(calls, fn {call, groups} -> {call, ids[groups]} end)
  end

  # The groups of targets of the places where the caller makes a dispatched
  # call, by the id of the called method.
  defp places(index, caller, nodes) do
    for %{"kind" => "call", "dispatch" => true, "method" => key} = node <- nodes,
        %Element{} = target <- [index.functions[key]] do
      {target.id, index.places[{caller.id, target.id, node}]}
    end
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
  end

  @doc """
  The methods that the dispatched calls on `this` of a method reach for
  sure, by the ids of the calling and the called method, sorted. Where
  each `exposes`, `listens` and `handles` link of a method names the
  `beans` it is called on and no `calls` link leads to the method
  (directly, or dispatched to a method it overrides or implements), it
  runs once on an object of each class that all these links name. A call
  on `this` then runs the method of each of them, though one object runs
  one alone.
  """
  @spec certain(t(), [SdmapSdk.Link.t()]) :: %{{String.t(), String.t()} => [String.t()]}
  def certain(index, links) do
    entered =
      links
      |> Enum.filter(&(&1.type in @entries))
      |> Enum.group_by(& &1.from, & &1.attributes["beans"])
      |> Enum.filter(fn {_id, lists} -> Enum.all?(lists, &is_list/1) end)

    called = if entered == [], do: nil, else: called(index, links)

    for {id, [first | rest]} <- entered,
        not MapSet.member?(called, id),
        %Element{} = caller <- [index.by_id[id]],
        beans = Enum.filter(first, fn key -> Enum.all?(rest, &(key in &1)) end),
        {target, _node} <- this_calls(caller, index.functions),
        called = %{called_of(index, target) | keys: MapSet.new()},
        [_ | _] = found <- [exact_targets(index, called, beans)],
        into: %{} do
      {{id, target.id}, found |> Enum.map(&elem(&1, 1).id) |> Enum.uniq() |> Enum.sort()}
    end
  end

  # The ids of the methods that a `calls` link leads to, with those that
  # a dispatched one may run instead.
  defp called(index, links) do
    for %{type: "calls", to: to, attributes: a} <- links,
        below = if(a["dispatch"] == true, do: Map.get(index.implementations, to, []), else: []),
        id <- [to | Enum.map(below, & &1.id)],
        into: MapSet.new(),
        do: id
  end

  @doc """
  The ids of the methods to follow for a `calls` link: a call that is not
  dispatched reaches the called method alone. A dispatched one reaches
  the called method and those that override or implement it, directly or
  further down (`below`). Where `reached/2` has the methods that its
  places reach (`ids`, nil for none), these take the place of the methods
  with code (`code?` says whether the method of an id has code in the
  map). A method without code stays: it stands for classes that the map
  does not hold (the proxy of a repository interface), which `reached/2`
  cannot rule out, and what the map says about it holds whichever class
  runs.
  """
  @spec followed(SdmapSdk.Link.t(), [String.t()] | nil, [String.t()], (String.t() -> boolean())) ::
          [String.t()]
  def followed(%SdmapSdk.Link{attributes: %{"dispatch" => true}, to: to}, nil, below, _code?),
    do: [to | below]

  def followed(%SdmapSdk.Link{attributes: %{"dispatch" => true}, to: to}, ids, below, code?),
    do: Enum.uniq(ids ++ Enum.reject([to | below], code?))

  def followed(%SdmapSdk.Link{to: to}, _ids, _below, _code?), do: [to]

  # ---- Implementations ----

  @doc """
  For each method that other methods override: the methods with code that
  a call of it marked `dispatch: true` may reach, by the method's id: the
  method itself if it has code, then every method with code that
  overrides or implements it, directly or further down, by key and id.

  A bridge method (`access` has `bridge`, such as the `handle(Object)`
  that javac adds to a class implementing `Handler<String>`) stands for
  the method of its class that it calls: it is replaced by that method,
  if it has code, and every method with code that overrides or implements
  it, directly or further down. A bridge that calls no method of its class, or several,
  which javac never produces, stays.
  """
  @spec implementations([Element.t()], [SdmapSdk.Link.t()]) ::
          %{String.t() => [Element.t()]}
  def implementations(elements, links) do
    by_id = Map.new(elements, &{&1.id, &1})

    overriders =
      for l <- links,
          l.type in ["overrides", "implements"],
          Map.has_key?(by_id, l.from) and Map.has_key?(by_id, l.to),
          reduce: %{} do
        acc -> Map.update(acc, l.to, [l.from], &[l.from | &1])
      end

    delegates = delegates(links, by_id)

    for {id, _} <- overriders, into: %{} do
      called = by_id[id]

      others =
        id
        |> overriding(overriders, %{id => true})
        |> Map.delete(id)
        |> Map.keys()
        |> Enum.map(&by_id[&1])
        |> Enum.reject(&abstract?/1)
        |> Enum.sort_by(&{&1.key, &1.id})

      first = if abstract?(called), do: [], else: [called]

      methods =
        (first ++ others)
        |> Enum.flat_map(&unbridge(&1, delegates, overriders, by_id))
        |> Enum.uniq_by(& &1.id)

      {id, methods}
    end
  end

  # The method of its own class that each bridge method calls, by the
  # bridge's id, where there is exactly one.
  defp delegates(links, by_id) do
    for l <- links,
        l.type == "calls",
        from = by_id[l.from],
        to = by_id[l.to],
        from != nil and to != nil and bridge?(from),
        to.type == "function" and to.parent == from.parent and not bridge?(to),
        reduce: %{} do
      acc -> Map.update(acc, from.id, [to], &[to | &1])
    end
    |> Enum.flat_map(fn
      {id, [to]} -> [{id, to}]
      _several -> []
    end)
    |> Map.new()
  end

  # A bridge as the method it calls, if it has code, and the methods with
  # code that override that one, sorted; any other method as itself.
  defp unbridge(method, delegates, overriders, by_id) do
    case delegates[method.id] do
      nil ->
        [method]

      to ->
        others =
          to.id
          |> overriding(overriders, %{to.id => true})
          |> Map.delete(to.id)
          |> Map.keys()
          |> Enum.map(&by_id[&1])
          |> Enum.reject(&abstract?/1)
          |> Enum.sort_by(&{&1.key, &1.id})

        if abstract?(to), do: others, else: [to | others]
    end
  end

  defp bridge?(element), do: "bridge" in Map.get(element.attributes, "access", [])

  defp overriding(id, overriders, seen) do
    overriders
    |> Map.get(id, [])
    |> Enum.reduce(seen, fn from, seen ->
      if Map.has_key?(seen, from),
        do: seen,
        else: overriding(from, overriders, Map.put(seen, from, true))
    end)
  end

  # A method without code in the map: abstract, or inherited from a
  # library type (attribute `inherited`), whose code is not in the map.
  defp abstract?(element),
    do:
      "abstract" in Map.get(element.attributes, "access", []) or
        Map.has_key?(element.attributes, "inherited")

  @doc """
  The name of a class as code outside it writes it: its own name after
  those of the classes it is nested in, such as `Outer.Inner`, or `Op.ADD`
  for the class body of an enum constant.
  """
  @spec class_name(t(), Element.t()) :: String.t()
  def class_name(index, %Element{} = class), do: class_name(index, class, 0)

  defp class_name(index, class, depth) do
    case index.by_id[class.parent] do
      %Element{type: "unit"} = outer when depth < 32 ->
        class_name(index, outer, depth + 1) <> "." <> class.name

      _ ->
        class.name
    end
  end

  # ---- Classes ----

  # The classes directly below each class, sorted.
  defp children(classes, by_id, links) do
    declared = for {key, class} <- classes, super <- supers(class), do: {super, key}

    # A method that implements or overrides another one makes its class a
    # subtype of the other's, also where the class does not name it.
    linked =
      for l <- links,
          l.type in ["implements", "overrides"],
          sub = class_of(by_id, by_id[l.from]),
          super = class_of(by_id, by_id[l.to]),
          sub != nil and super != nil and sub != super,
          do: {super, sub}

    for {super, sub} <- Enum.sort(Enum.uniq(declared ++ linked), :desc),
        Map.has_key?(classes, super) and Map.has_key?(classes, sub),
        reduce: %{} do
      acc -> Map.update(acc, super, [sub], &[sub | &1])
    end
  end

  defp class_of(by_id, %Element{type: "function", parent: parent}) do
    case by_id[parent] do
      %Element{type: "unit", key: key} -> key
      _ -> nil
    end
  end

  defp class_of(_by_id, _element), do: nil

  defp supers(%Element{attributes: a}) do
    [Map.get(a, "super") | Map.get(a, "interfaces", [])]
    |> Enum.filter(&is_binary/1)
  end

  # The classes below a class, transitively, in the order found.
  defp descendants(index, key), do: descendants(index, [key], MapSet.new([key]), [])

  defp descendants(_index, [], _seen, levels), do: levels |> Enum.reverse() |> Enum.concat()

  # Level by level: `keys` are the classes of one, those below them the next.
  defp descendants(index, keys, seen, levels) do
    {new, seen} =
      for key <- keys, sub <- Map.get(index.children, key, []), reduce: {[], seen} do
        {new, seen} ->
          if MapSet.member?(seen, sub),
            do: {new, seen},
            else: {[sub | new], MapSet.put(seen, sub)}
      end

    new = Enum.reverse(new)
    descendants(index, new, seen, if(new == [], do: levels, else: [new | levels]))
  end

  # Whether the object may be of the class: one that may have objects,
  # a bean if the field holds beans, with the field's type arguments.
  defp possible?(_index, nil, _beans?, _receiver, _args), do: false

  defp possible?(index, class, beans?, receiver, args) do
    instantiable?(class) and (not beans? or MapSet.member?(index.beans, class.id)) and
      (args == nil or arguments_match?(index, class, receiver, args))
  end

  # Whether objects of the class may exist: no interface, annotation or
  # abstract class.
  defp instantiable?(%Element{attributes: a}) do
    Map.get(a, "kind", "class") in ["class", "enum", "record"] and
      "abstract" not in Map.get(a, "access", [])
  end

  # The method among `owners` (by the key of their class) that objects of
  # the class run: the class's own, else that of the nearest class above
  # it, super classes before interfaces.
  defp nearest(index, key, owners), do: nearest(index, [key], owners, %{}, 0)

  defp nearest(_index, [], _owners, _seen, _depth), do: nil
  defp nearest(_index, _keys, _owners, _seen, depth) when depth > 64, do: nil

  defp nearest(index, [key | rest], owners, seen, depth) do
    cond do
      Map.has_key?(owners, key) ->
        owners[key]

      Map.has_key?(seen, key) ->
        nearest(index, rest, owners, seen, depth + 1)

      true ->
        ups =
          case index.classes[key],
            do: (
              nil -> []
              c -> supers(c)
            )

        nearest(index, rest ++ ups, owners, Map.put(seen, key, true), depth + 1)
    end
  end

  # ---- The call's field ----

  # The lambdas among `lambdas` that the caller creates itself (a lambda
  # node in its flow), where the call is not made on a field or a known
  # receiver: the object is one of them.
  defp local_lambdas(_lambdas, %{"receiver" => r}, _caller) when is_binary(r), do: []
  defp local_lambdas(_lambdas, _node, nil), do: []

  defp local_lambdas(lambdas, _node, %Element{attributes: a}) do
    created =
      for %{"kind" => "call", "lambda" => true, "method" => key} <- flow_nodes(a),
          into: MapSet.new(),
          do: key

    Enum.filter(lambdas, &MapSet.member?(created, &1.key))
  end

  defp flow_nodes(attributes) do
    case Map.get(attributes, "control_flow") do
      %{"nodes" => nodes} when is_list(nodes) -> nodes
      _ -> []
    end
  end

  # Where the object of the call comes from: fields (`{"field", name}`)
  # and methods (`{"method", key}`) of `this`, or `:unknown`.
  defp origins(_index, _node, nil, _class, _related, _lambdas), do: :unknown

  defp origins(index, node, %Element{} = caller, class, related, lambdas) do
    {caller, value} = object(index, node, caller)

    context = %{
      index: index,
      nodes: flow_nodes(caller.attributes),
      parameters: Map.get(caller.attributes, "parameters", []),
      plain: get_in(caller.attributes, ["control_flow", "plain_parameters"]) || [],
      class: class,
      related: related,
      lambdas?: lambdas != []
    }

    case origin(context, value, 0) do
      [] -> :unknown
      refs -> if :unknown in refs, do: :unknown, else: Enum.uniq(refs)
    end
  end

  @doc false
  # The object of a call as a value, with the method in whose flow the
  # value lies: the call's `on`. Two objects come from elsewhere. A
  # reference to a method of the object that a call hands on (`Port::run`,
  # a lambda node without `on`) runs on what the call that gets the
  # reference is made on. In the body of a lambda, a parameter is a value
  # that the lambda captures, or else what the call that gets the lambda
  # gives it, in the method that creates the lambda.
  @spec object(t(), map(), Element.t()) :: {Element.t(), map() | nil}
  def object(index, node, caller) do
    nodes = flow_nodes(caller.attributes)

    case {node, index.created[caller.key]} do
      {%{"lambda" => true}, _} when not is_map_key(node, "on") ->
        {caller, given(nodes, Enum.find_index(nodes, &(&1 == node)), 0)}

      {%{"on" => %{"parameter" => p}}, {creator, i}} when is_integer(p) ->
        creator = index.functions[creator]
        nodes = flow_nodes(creator.attributes)
        this = if "static" in Map.get(caller.attributes, "access", []), do: 0, else: 1
        captured = nodes |> Enum.at(i) |> Map.get("from", []) |> Enum.drop(this)
        own = p - length(captured)
        {creator, if(own < 0, do: Enum.at(captured, p), else: given(nodes, i, own))}

      _ ->
        {caller, node["on"]}
    end
  end

  # What the lambda of node `i` gets as its parameter `n`: what the node
  # says, else, for the first, what the call that gets it is made on.
  defp given(nodes, i, n) do
    case Enum.at(nodes, i) do
      %{"receives" => values} -> Enum.at(values, n)
      _ when n == 0 -> Enum.find_value(nodes, &if(gets?(&1, i), do: &1["on"]))
      _ -> nil
    end
  end

  defp gets?(node, i), do: %{"node" => i} in List.wrap(node["from"])

  # The origins of a value; none for a value that cannot hold the object.
  defp origin(_context, _value, depth) when depth > 16, do: [:unknown]
  defp origin(_context, %{"constant" => _}, _depth), do: []
  defp origin(_context, %{"computed" => _}, _depth), do: []

  defp origin(context, %{"field" => name, "of" => %{"this" => true}}, _depth),
    do: typed(context, field(context.index, context.class, name, 0)["type"], [{"field", name}])

  defp origin(context, %{"static" => static}, _depth) when is_binary(static) do
    with [class, name] <- String.split(static, "#", parts: 2),
         %{"type" => type} <- field(context.index, class, name, 64) do
      typed(context, type, [:unknown])
    else
      _ -> [:unknown]
    end
  end

  defp origin(context, %{"one_of" => values}, depth) when is_list(values),
    do: Enum.flat_map(values, &origin(context, &1, depth + 1))

  defp origin(context, %{"parameter" => i}, _depth) when is_integer(i),
    do:
      if(i in context.plain,
        do: [],
        else: typed(context, Enum.at(context.parameters, i), [:unknown])
      )

  defp origin(context, %{"node" => i}, depth) when is_integer(i) do
    case Enum.at(context.nodes, i) do
      %{"kind" => "call", "lambda" => true} ->
        if context.lambdas?, do: [:unknown], else: []

      %{"kind" => "call", "method" => key} = call when is_binary(key) ->
        returned(context, call, context.index.functions[key], depth)

      _ ->
        [:unknown]
    end
  end

  defp origin(_context, _value, _depth), do: [:unknown]

  @doc false
  # The keys of the classes and lambdas whose objects a value in the flow of
  # `m` can be, by all code of the map, or `:unknown`.
  @spec made_anywhere(t(), Element.t(), map()) :: [String.t()] | :unknown
  def made_anywhere(index, m, value), do: made(index, m, value, 0)

  @doc false
  # The field, with the class that declares it as `in`, or nil.
  @spec field(t(), String.t(), String.t()) :: map() | nil
  def field(index, class, name), do: field(index, class, name, 0)

  # The keys of the classes and lambdas whose objects a value in the flow of
  # method `m` can be, or `:unknown` unless the map shows all of them.
  defp made(_index, _m, _value, depth) when depth > 16, do: :unknown
  defp made(_index, _m, %{"constant" => _}, _depth), do: []

  defp made(index, _m, %{"class" => class}, _depth),
    do: if(Map.has_key?(index.classes, class), do: [class], else: :unknown)

  defp made(index, m, %{"one_of" => values}, depth) when is_list(values),
    do: all_made(index, for(v <- values, do: {m, v}), depth)

  defp made(index, m, %{"field" => name, "of" => %{"this" => true}}, depth),
    do: made_in_field(index, owner_key(index, m), name, depth)

  # A field of another object, whose class the map shows.
  defp made(index, m, %{"field" => name, "of" => %{} = of}, depth) do
    case made(index, m, of, depth + 1) do
      [class] -> made_in_field(index, class, name, depth)
      _ -> :unknown
    end
  end

  defp made(index, _m, %{"static" => static}, _depth) when is_binary(static) do
    with [class, name] <- String.split(static, "#", parts: 2),
         %{} = field <- field(index, class, name, 64) do
      known(index, field["objects"] || only_class(index, field["type"]))
    else
      _ -> :unknown
    end
  end

  defp made(index, m, %{"node" => i}, depth) when is_integer(i),
    do: made_by(index, m, Enum.at(flow_nodes(m.attributes), i), depth)

  # What the callers pass; a method that hands its own parameter on to
  # itself adds nothing. Each level counts as several, to bound them.
  defp made(index, m, %{"parameter" => i} = parameter, depth) when is_integer(i) do
    passed =
      for {key, n} <- index.passed[m.key] || [],
          caller = index.functions[key],
          node = Enum.at(flow_nodes(caller.attributes), n),
          # `nil` for one that the flow does not know, which has to stay.
          value <- [Enum.at(node["from"] || [], i)],
          {key, value} != {m.key, parameter},
          do: {caller, value}

    if passed == [], do: :unknown, else: all_made(index, passed, depth + 3)
  end

  defp made(_index, _m, _value, _depth), do: :unknown

  defp all_made(index, values, depth) do
    Enum.reduce_while(values, [], fn {m, value}, acc ->
      case made(index, m, value, depth + 1) do
        :unknown -> {:halt, :unknown}
        keys -> {:cont, keys ++ acc}
      end
    end)
  end

  defp made_by(index, _m, %{"kind" => "create", "class" => class} = node, _depth)
       when not is_map_key(node, "objects"),
       do: if(Map.has_key?(index.classes, class), do: [class], else: :unknown)

  defp made_by(_index, _m, %{"kind" => "call", "lambda" => true, "method" => key}, _depth),
    do: [key]

  defp made_by(index, m, %{"objects" => values}, depth),
    do: all_made(index, for(v <- values, do: {m, v}), depth)

  defp made_by(
         %{functions: functions} = index,
         m,
         %{"kind" => "call", "method" => key} = call,
         depth
       )
       when is_map_key(functions, key) do
    callee = functions[key]

    methods =
      if call["dispatch"] == true,
        do: growing(index, m, call["on"], callee) || any(index, callee),
        else: [{nil, callee}]

    if is_list(methods) and Enum.all?(methods, fn {_class, x} -> whole?(x) end),
      do: all_made(index, given_back(methods, m, call), depth),
      else: :unknown
  end

  defp made_by(_index, _m, _node, _depth), do: :unknown

  # What the methods return, each with the method to look at: a parameter is
  # what the call passes, `this` an object of the class that runs it.
  defp given_back(methods, m, call) do
    for {class, x} <- methods, %{"kind" => "return"} = n <- flow_nodes(x.attributes) do
      case n["value"] do
        %{"parameter" => i} -> {m, Enum.at(call["from"] || [], i)}
        %{"this" => true} when class != nil -> {x, %{"class" => class}}
        value -> {x, value}
      end
    end
  end

  # The methods that a dispatched call may run, for an object of any class.
  defp any(index, callee) do
    case Map.get(index.implementations, callee.id, [callee]) do
      [] -> :unknown
      methods -> for x <- methods, do: {nil, x}
    end
  end

  # Those of a call on the field whose classes are being collected (see
  # `grown/5`), each with the class that runs it; nil for another call.
  defp growing(index, m, %{"field" => name, "of" => %{"this" => true}}, callee) do
    field = field(index, owner_key(index, m), name, 0)

    case field && index.growing[{field["in"], name}] do
      nil -> nil
      [] -> []
      keys -> with [] <- run_for(index, callee, keys), do: :unknown
    end
  end

  defp growing(_index, _m, _on, _callee), do: nil

  defp whole?(%Element{attributes: a}),
    do: is_map(a["control_flow"]) and a["control_flow"]["truncated"] != true

  defp known(index, classes) do
    if classes != [] and Enum.all?(classes, &is_map_key(index.classes, &1)),
      do: classes,
      else: :unknown
  end

  # The class of any object of a type that has no classes below it; an
  # interface may have lambdas.
  defp only_class(index, type) do
    case index.classes[type] do
      %{attributes: %{"kind" => "interface"}} -> []
      %{} -> if index.children[type], do: [], else: [type]
      nil -> []
    end
  end

  # What the code writes to a field that nothing else writes, or what the
  # collection there holds.
  defp made_in_field(index, class, name, depth) do
    case field(index, class, name, 0) do
      %{"objects" => classes} -> known(index, classes)
      _ -> made_written(index, class, name, depth)
    end
  end

  @doc false
  # The field, if its writes in the map are all there are: no framework
  # writes it, and the flow of each method that may is whole.
  @spec written_in_sight(t(), String.t(), String.t()) :: map() | nil
  def written_in_sight(index, class, name) do
    with %{"in" => owner, "annotations" => []} = field <- field(index, class, name),
         false <- is_map_key(field, "objects"),
         false <- Enum.any?(writers(index, owner, field["access"]), &(&1 in index.cut)) do
      field
    else
      _ -> nil
    end
  end

  # The outermost classes whose code may write a field of `class`.
  defp writers(index, class, access) do
    cond do
      "private" in access or "final" in access ->
        [outermost(class)]

      "public" in access ->
        index.cut

      true ->
        Enum.filter(index.cut, &(package(&1) == package(class))) ++ below(index, class, access)
    end
  end

  defp below(index, class, access),
    do: if("protected" in access, do: Enum.map(descendants(index, class), &outermost/1), else: [])

  defp package(class), do: String.replace(class, ~r/[^.]*$/, "")

  defp made_written(index, class, name, depth) do
    with %{"in" => class, "annotations" => [], "access" => access} <- field(index, class, name, 0),
         true <- "private" in access or "final" in access,
         false <- MapSet.member?(index.cut, outermost(class)),
         [_ | _] = values <- index.written[{class, name}] do
      values = for {key, value} <- values, do: {index.functions[key], value}
      grown(index, {class, name}, values, {[], %{}}, depth)
    else
      _ -> :unknown
    end
  end

  # What `values` put into a field that they may read themselves
  # (`state = state.next()`): first what they give without it, then what
  # they give for each class that came up (`new`), until none does.
  defp grown(%{growing: growing}, field, _values, _found, _depth) when is_map_key(growing, field),
    do: growing[field]

  defp grown(index, field, values, {new, known}, depth) do
    known = for key <- new, into: known, do: {key, true}

    case all_made(%{index | growing: Map.put(index.growing, field, new)}, values, depth) do
      :unknown -> :unknown
      keys -> more(index, field, values, {fresh(keys, known), known}, depth)
    end
  end

  defp more(_index, _field, _values, {[], known}, _depth), do: Map.keys(known)
  defp more(index, field, values, found, depth), do: grown(index, field, values, found, depth)

  defp fresh(keys, known), do: for(key <- keys, not is_map_key(known, key), uniq: true, do: key)

  # What a call gives. A plain value holds no object of the map. A method
  # outside the map gives what it is made on or is given. A call on `this` of a
  # getter gives its field, of another method the method (an injection
  # point such as a `@Lookup` method).
  defp returned(_context, %{"plain_result" => true}, _callee, _depth), do: []

  defp returned(context, %{"method" => key} = call, nil, depth) do
    on = if Map.has_key?(call, "on"), do: [call["on"]], else: []
    values = Enum.flat_map(on ++ (call["from"] || []), &origin(context, &1, depth + 1))
    typed(context, return_type(key), values)
  end

  defp returned(context, call, %Element{key: key, attributes: a}, _depth) do
    case {call, a} do
      {%{"this" => true}, %{"property" => %{"access" => "read", "name" => name}}} ->
        [{"field", name}]

      {%{"this" => true}, _} ->
        [{"method", key}]

      _ ->
        typed(context, a["returns"], [:unknown])
    end
  end

  # `origins` if a value of the type may hold the object, else none: no
  # class of the map that is neither above nor below the receiver does.
  defp typed(context, type, origins) do
    type = type && erased(type)

    if Map.has_key?(context.index.classes, type) and type not in context.related,
      do: [],
      else: origins
  end

  # The class a method returns, from the descriptor in its key; nil for
  # an array or no descriptor.
  defp return_type(key) do
    case key |> String.split(")") |> List.last() do
      "L" <> class -> class |> String.trim_trailing(";") |> String.replace("/", ".")
      _ -> nil
    end
  end

  # The class and the classes above it.
  defp ancestors(index, key), do: ancestors(index, [key], MapSet.new([key]), 0)

  defp ancestors(_index, [], seen, _depth), do: MapSet.to_list(seen)
  defp ancestors(_index, _keys, seen, depth) when depth > 256, do: MapSet.to_list(seen)

  defp ancestors(index, [key | rest], seen, depth) do
    ups =
      case index.classes[key] do
        nil -> []
        class -> Enum.reject(supers(class), &MapSet.member?(seen, &1))
      end

    ancestors(index, rest ++ ups, Enum.into(ups, seen), depth + 1)
  end

  @doc false
  # The beans at an injection point of the object's class, or of the
  # classes below it that have the point: their keys, `:unknown` where
  # the point does not name them, `:none` without a point.
  @spec point(t(), String.t() | nil, {String.t(), String.t()}) ::
          [String.t()] | :unknown | :none
  def point(_index, nil, _ref), do: :none

  def point(index, class, {kind, name}) do
    own = fn key ->
      case index.classes[key] do
        %Element{id: id} -> Map.fetch(index.points, {id, kind, name})
        nil -> :error
      end
    end

    found =
      case own.(class) do
        {:ok, beans} -> [beans]
        :error -> for key <- descendants(index, class), {:ok, beans} <- [own.(key)], do: beans
      end

    cond do
      found == [] -> :none
      Enum.all?(found, &is_list/1) -> Enum.concat(found)
      true -> :unknown
    end
  end

  # The field `name` of a class or of its super classes, as recorded, with
  # the class that declares it (`in`).
  defp field(_index, _class, _name, depth) when depth > 64, do: nil

  defp field(index, class, name, depth) do
    case index.classes[class] do
      %Element{attributes: a} ->
        case Enum.find(Map.get(a, "fields", []), &(is_map(&1) and &1["name"] == name)) do
          nil -> field(index, a["super"], name, depth + 1)
          field -> Map.put(field, "in", class)
        end

      nil ->
        nil
    end
  end

  # The field as %{class:, type:, generic:} if the call can be made on
  # it: it is of the receiver type or has it as a type argument.
  defp declared(index, class, name, receiver) do
    with %{"type" => type} = f <- field(index, class, name, 0),
         generic = f["generic_type"] || type,
         true <- type == receiver or receiver in Enum.map(arguments(generic), &erased/1) do
      %{class: class, type: type, generic: generic}
    else
      _ -> nil
    end
  end

  # In a lambda's body, the field read on the line that creates the
  # lambda, before it: the nearest such read of a field of the receiver
  # type or with it as a type argument.
  defp creation_field(_index, nil, _receiver), do: nil

  defp creation_field(index, %Element{key: key}, receiver) do
    with {creator, i} <- index.created[key],
         nodes = flow_nodes(index.functions[creator].attributes),
         %{"line" => line} when is_integer(line) <- Enum.at(nodes, i) do
      nodes
      |> Enum.take(i)
      |> Enum.reverse()
      |> Enum.take_while(&(&1["line"] == line and &1["kind"] not in @boundaries))
      |> Enum.find_value(fn
        %{"kind" => "read", "class" => class, "field" => name} ->
          declared(index, class, name, receiver)

        _ ->
          nil
      end)
    else
      _ -> nil
    end
  end

  # Whether the caller's class gets the field's type, or the receiver,
  # injected.
  defp injected?(index, %Element{parent: parent}, field, receiver) do
    Enum.any?([field.type, receiver], fn key ->
      case index.classes[key] do
        %Element{id: id} -> MapSet.member?(index.injects, {parent, id})
        nil -> false
      end
    end)
  end

  # The type arguments the field gives the receiver, if it is of that
  # type with arguments; nil otherwise.
  defp type_arguments(%{type: type, generic: generic}, receiver) do
    case arguments(generic) do
      [_ | _] = args when type == receiver -> args
      _ -> nil
    end
  end

  # Whether the nearest generic super type of the class with the
  # receiver's name gives it the same type arguments (or ones that do not
  # tell: type variables, wildcards, or none known).
  defp arguments_match?(index, class, receiver, args) do
    case generic_super(index, class, receiver, 0) do
      nil ->
        true

      theirs ->
        theirs = arguments(theirs)

        length(theirs) != length(args) or
          Enum.zip(theirs, args) |> Enum.all?(fn {a, b} -> open?(a) or open?(b) or a == b end)
    end
  end

  defp generic_super(_index, _class, _receiver, depth) when depth > 64, do: nil

  defp generic_super(index, %Element{attributes: a} = class, receiver, depth) do
    generics = [Map.get(a, "generic_super") | Map.get(a, "generic_interfaces") || []]

    case Enum.find(generics, &(is_binary(&1) and erased(&1) == receiver)) do
      nil ->
        for(s <- supers(class), up = index.classes[s], up != nil, do: up)
        |> Enum.find_value(&generic_super(index, &1, receiver, depth + 1))

      found ->
        found
    end
  end

  # A type variable (a name without a package) or a wildcard.
  defp open?(type), do: String.starts_with?(type, "?") or not String.contains?(type, ".")

  # The top-level type arguments of "a.B<C, d.E<F>>": ["C", "d.E<F>"].
  defp arguments(type) do
    case String.split(type, "<", parts: 2) do
      [_base, rest] -> rest |> String.replace_suffix(">", "") |> split_top()
      _ -> []
    end
  end

  defp split_top(s) do
    {parts, current, _} =
      s
      |> String.graphemes()
      |> Enum.reduce({[], "", 0}, fn
        ",", {parts, current, 0} -> {[current | parts], "", 0}
        "<" = c, {parts, current, d} -> {parts, current <> c, d + 1}
        ">" = c, {parts, current, d} -> {parts, current <> c, d - 1}
        c, {parts, current, d} -> {parts, current <> c, d}
      end)

    Enum.reverse([current | parts]) |> Enum.map(&String.trim/1)
  end

  defp erased(type), do: type |> String.split("<", parts: 2) |> hd()

  # ---- Methods ----

  @doc false
  # The key of the class of a method.
  @spec owner_key(t(), Element.t()) :: String.t()
  def owner_key(index, %Element{parent: parent, key: key}) do
    case index.by_id[parent] do
      %Element{type: "unit", key: class} -> class
      _ -> key |> String.split("#", parts: 2) |> hd()
    end
  end

  defp code?(%Element{attributes: a}),
    do: "abstract" not in Map.get(a, "access", []) and not Map.has_key?(a, "inherited")

  @doc false
  @spec lambda?(Element.t()) :: boolean()
  def lambda?(%Element{attributes: a}), do: "synthetic" in Map.get(a, "access", [])
end
