# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapReach.Entries do
  @moduledoc """
  What the methods behind an entry call for that entry, where the map shows
  the objects that they work on: the attribute `calls` of the `exposes`,
  `listens` and `handles` links.

  `send(port)` with `port.run()` runs `PdfPort.run()` for the endpoint that
  calls `send(new PdfPort())`, and `CsvPort.run()` for the one that calls
  `send(new CsvPort())`.

  From the method of the entry on, each method that the code calls is
  visited with the objects that it runs on and gets there, until nothing
  new comes up. An object is known by its class, or is a lambda. For one
  that this code makes itself, the fields are known too, so that
  `new Sender(new PdfPort()).send()` leads to `PdfPort`. Everything that
  the code hands to one method, or stores in one field, for the entry comes
  together.
  Whatever the code does not show is any object, for which the call
  reaches what it does without an entry (`SdmapReach.Dispatch.targets/5`).

  Only code that leads to a call that depends on such an object is
  visited, up to a number of methods; an entry with more gets no `calls`.
  """

  alias SdmapReach.{CallTargets, Dispatch}
  alias SdmapSdk.{Element, Link}

  @entries ["exposes", "listens", "handles"]
  # Visits of methods for one entry, and objects of one value.
  @max_visits 2000
  @max_objects 16
  @max_depth 16

  @doc """
  The links, those of the entries with the attribute `calls` where a method
  behind the entry calls less there than it does otherwise. A link that has
  `calls` keeps it. `targets` is what the calls of the whole map run.
  """
  @spec calls([Element.t()], [Link.t()], CallTargets.t()) :: [Link.t()]
  def calls(elements, links, targets) do
    by_id = Map.new(elements, &{&1.id, &1})
    entered = for l <- links, entry?(l, by_id), uniq: true, do: l.from

    if entered == [] do
      links
    else
      ctx = context(targets, elements, links, entered)
      entry? = &(is_map_key(ctx.relevant, &1.from) and entry?(&1, by_id))

      links
      |> Enum.map_reduce(
        %{},
        &if(entry?.(&1), do: entry(&1, &2, ctx), else: {&1, &2})
      )
      |> elem(0)
    end
  end

  @doc """
  For readers that show a method and not an entry: the `calls` of the
  entries of each method that runs for them alone, by its id. Of a method
  behind several entries, what any of them calls. A method that code calls
  too, or with an entry without `calls`, is left out.
  """
  @spec by_method([Link.t()], %{String.t() => Element.t()}, %{String.t() => [Element.t()]}) ::
          %{String.t() => %{String.t() => [String.t()]}}
  def by_method(links, by_id, implementations) do
    serving =
      for %{type: type} = l when type in @entries <- links,
          is_map_key(by_id, l.from),
          is_map(l.attributes["calls"]) or entry?(l, by_id),
          reduce: %{} do
        acc -> Map.update(acc, l.from, [l.attributes["calls"]], &[l.attributes["calls"] | &1])
      end

    serving = Map.filter(serving, fn {_method, lists} -> Enum.all?(lists, &is_map/1) end)

    called =
      for %{type: "calls", to: to} <- links,
          serving != %{},
          id <- [to | Enum.map(Map.get(implementations, to, []), & &1.id)],
          uniq: true,
          do: id

    serving
    |> Map.drop(called)
    |> Map.new(fn {id, lists} -> {id, Enum.reduce(lists, &either/2)} end)
  end

  @doc """
  The calls behind each method of `by_method/3`: of the graph `calls` (the
  ids of the methods that each method calls), the part that the method
  reaches, where the methods named call what serves the entries alone,
  and with what `always` runs besides.
  """
  @spec behind(
          %{String.t() => %{String.t() => [String.t()]}},
          %{String.t() => [String.t()]},
          %{String.t() => [String.t()]}
        ) :: %{String.t() => %{String.t() => [String.t()]}}
  def behind(by_method, calls, always \\ %{}) do
    Map.new(by_method, fn {method, named} ->
      own =
        for {id, ids} <- named, into: %{} do
          serving = Map.new(ids, &{&1, true})
          to = calls |> Map.get(id, []) |> Enum.filter(&is_map_key(serving, &1))
          {id, to ++ Map.get(always, id, [])}
        end

      {method, followed([method], &(own[&1] || Map.get(calls, &1, [])), %{})}
    end)
  end

  defp followed([], _next, seen), do: seen
  defp followed([id | rest], next, seen) when is_map_key(seen, id), do: followed(rest, next, seen)

  defp followed([id | rest], next, seen) do
    to = next.(id)
    followed(to ++ rest, next, Map.put(seen, id, to))
  end

  # What one of two entries calls; a method that one does not name calls
  # all it can.
  defp either(a, b),
    do: for({id, to} <- a, is_map_key(b, id), into: %{}, do: {id, Enum.uniq(to ++ b[id])})

  # A contract with the address of the method itself, for callers in other
  # artifacts, is no entry of its own: it may get any object.
  defp entry?(%{type: type, attributes: a} = link, by_id) do
    type in @entries and not is_map_key(a, "calls") and
      (is_map_key(a, "beans") or address(by_id[link.to]) != by_id[link.from].key)
  end

  defp address(%Element{attributes: %{"contract" => %{"address" => address}}}), do: address
  defp address(_contract), do: nil

  # ---- The code that matters ----

  # `open`: the methods with a dispatched call that may reach several
  # methods, or with one of a library that may run several (`handed`, on
  # the `types` of that library); `relevant`: these, those that
  # store an object in a field of a type with several classes, and all that
  # lead to one of them.
  defp context(targets, elements, links, entered) do
    index = CallTargets.index(targets, elements)
    calls = for %{type: "calls"} = l <- links, do: l
    several? = &(length(Map.get(index.implementations, &1, [])) > 1)

    dispatching =
      for %{attributes: %{"dispatch" => true}} = l <- calls,
          several?.(l.to),
          uniq: true,
          do: l.from

    handing =
      for {_key, m} <- index.functions,
          %{"handed" => [_, _ | _], "method" => key, "on" => _} <- nodes(m),
          do: {m.id, key |> String.split("#") |> hd()}

    types = Map.new(handing, fn {_id, type} -> {type, true} end)
    open = Map.new(dispatching ++ Enum.map(handing, &elem(&1, 0)), &{&1, true})

    stores =
      for {{class, name}, writes} <- index.written,
          field = Dispatch.field(index, class, name),
          is_map_key(types, field["type"]) or several_classes?(index, field["type"]),
          {key, _value} <- writes,
          uniq: true,
          do: index.functions[key].id

    steps = for l <- calls, to <- [l.to | below(index, l)], do: {l.from, to}
    callers = Enum.group_by(steps, &elem(&1, 1), &elem(&1, 0))
    called = Enum.group_by(steps, &elem(&1, 0), &elem(&1, 1))
    behind = leading(entered, called, %{})

    ctx = %{
      index: index,
      reached:
        Map.filter(CallTargets.reached(targets), fn {{from, _to}, _ids} ->
          is_map_key(open, from) and is_map_key(behind, from)
        end),
      open: open,
      types: types,
      relevant: leading(Map.keys(open) ++ stores, callers, %{}),
      calls: Enum.group_by(calls, & &1.from)
    }

    flows =
      for {id, _} <- behind,
          m = index.by_id[id],
          entered?(m, ctx),
          into: %{},
          do: {id, flow(m, ctx)}

    Map.put(ctx, :flows, flows)
  end

  # What a visit needs of a method: its nodes by position, those that say
  # something here, and the methods that its nodes and its links call.
  defp flow(m, ctx) do
    nodes = nodes(m)
    whole? = whole?(m)
    shown = if whole?, do: Map.new(nodes, &{&1["method"], true}), else: %{}

    open =
      for l <- Map.get(ctx.calls, m.id, []),
          (whole? and l.attributes["handed"] == true) or
            not is_map_key(shown, ctx.index.by_id[l.to].key),
          do: l

    %{
      at: List.to_tuple(nodes),
      steps: if(whole?, do: Enum.filter(nodes, &step?(&1, ctx)), else: []),
      links: open
    }
  end

  defp step?(%{"kind" => "write", "class" => class, "field" => name}, ctx),
    do: of_interest?(ctx, (Dispatch.field(ctx.index, class, name) || %{})["type"])

  defp step?(%{"kind" => "return"}, _ctx), do: true

  defp step?(node, ctx) do
    called = ctx.index.functions[node["method"]]

    is_map_key(node, "handed") or
      (called != nil and
         (is_map_key(node, "lambda") or entered?(called, ctx) or
            (node["dispatch"] == true and is_map_key(ctx.index.implementations, called.id))))
  end

  defp below(index, %{attributes: %{"dispatch" => true}, to: to}),
    do: for(m <- Map.get(index.implementations, to, []), do: m.id)

  defp below(_index, _link), do: []

  # The methods, and those that `steps` lead to from them.
  defp leading([], _steps, seen), do: seen

  defp leading([id | rest], steps, seen) do
    if is_map_key(seen, id),
      do: leading(rest, steps, seen),
      else: leading(Map.get(steps, id, []) ++ rest, steps, Map.put(seen, id, true))
  end

  defp of_interest?(ctx, type),
    do: is_map_key(ctx.types, type) or several_classes?(ctx.index, type)

  defp several_classes?(index, type) do
    case index.classes[type] do
      nil -> false
      class -> class.attributes["kind"] == "interface" or is_map_key(index.children, type)
    end
  end

  # ---- One entry ----

  # The state: `values` has the objects of each parameter, result, field and
  # `this` met so far (`:any` for any object), `asks` who has to look again
  # when one of them grows, `to` the methods that each call reaches, and
  # `blank` the calls on a value for which no object came up, which in the end
  # count as calls on any object (`opened`). `known` keeps what is so for
  # every entry.
  defp entry(link, known, ctx) do
    index = ctx.index
    start = index.by_id[link.from]

    this =
      case link.attributes["beans"] do
        [_ | _] = beans -> for key <- beans, is_map_key(index.classes, key), do: {:class, key}
        _ -> :any
      end

    state = %{
      values: %{},
      asks: %{},
      to: %{},
      blank: %{},
      opened: %{},
      known: known,
      seen: %{},
      visits: 0,
      queue: []
    }

    state =
      state |> given({:this, start.id}, if(this == [], do: :any, else: this)) |> visit(start.id)

    case run(state, ctx) do
      %{queue: []} = state -> {with_calls(link, state, ctx), state.known}
      state -> {link, state.known}
    end
  end

  defp with_calls(link, state, ctx) do
    lists =
      for {id, _} <- state.seen,
          is_map_key(ctx.open, id),
          links = Map.get(ctx.calls, id, []),
          here = links |> Enum.flat_map(&here(&1, state, ctx)) |> Enum.uniq() |> Enum.sort(),
          here != links |> Enum.flat_map(&usual(&1, ctx)) |> Enum.uniq() |> Enum.sort(),
          into: %{},
          do: {id, here}

    if lists == %{},
      do: link,
      else: %{link | attributes: Map.put(link.attributes, "calls", lists)}
  end

  defp here(%{attributes: %{"dispatch" => true}} = l, state, ctx) do
    case state.to[{l.from, l.to}] do
      nil -> usual(l, ctx)
      ids -> with_abstract(l, Map.keys(ids), ctx)
    end
  end

  defp here(%{attributes: %{"handed" => true}} = l, state, ctx),
    do: if(handed?(l, state, ctx), do: [l.to], else: [])

  defp here(l, _state, ctx), do: usual(l, ctx)

  # Whether a library may run the method for the entry: unless each node of
  # the caller that names it as `handed` runs others.
  defp handed?(l, state, ctx) do
    key = ctx.index.by_id[l.to].key
    named? = Enum.any?(nodes(ctx.index.by_id[l.from]), &(key in List.wrap(&1["handed"])))
    not named? or is_map_key(Map.get(state.to, {l.from, :handed}, %{key => true}), key)
  end

  defp usual(%{attributes: %{"dispatch" => true}} = l, ctx),
    do: with_abstract(l, ctx.reached[{l.from, l.to}] || [l.to | below(ctx.index, l)], ctx)

  defp usual(l, _ctx), do: [l.to]

  # A method without code stands for classes outside the map.
  defp with_abstract(l, ids, ctx),
    do: if(nodes(ctx.index.by_id[l.to]) == [], do: [l.to | ids], else: ids)

  defp run(%{visits: n} = state, _ctx) when n > @max_visits, do: %{state | queue: :too_many}

  defp run(%{queue: []} = state, ctx) do
    case for({id, calls} <- state.blank, call <- calls, do: {id, call}) do
      [] ->
        state

      calls ->
        again = for {id, _} <- calls, uniq: true, do: id
        opened = Map.new(calls, &{&1, true})
        run(%{state | blank: %{}, opened: Map.merge(state.opened, opened), queue: again}, ctx)
    end
  end

  defp run(%{queue: [id | queue]} = state, ctx) do
    # Calls that stay blank are found again.
    blank = Map.delete(state.blank, id)
    state = %{state | queue: queue, visits: state.visits + 1, blank: blank}
    m = ctx.index.by_id[id]

    flow = ctx.flows[id]
    placed = Enum.reduce(flow.steps, state, &node(&1, m, &2, ctx))

    # What a link does that no node shows is done with any object.
    flow.links
    |> Enum.filter(&(&1.attributes["handed"] != true or handed?(&1, placed, ctx)))
    |> Enum.flat_map(&usual(&1, ctx))
    |> Enum.reduce(placed, &unknown(&2, ctx.index.by_id[&1], ctx))
    |> run(ctx)
  end

  # A lambda gets what it captures where it is created.
  defp unknown(state, m, ctx) do
    if Dispatch.lambda?(m), do: enter(state, m, ctx), else: any(state, m, ctx)
  end

  defp any(state, m, ctx) do
    state = given(state, {:this, m.id}, :any)
    count = length(m.attributes["parameters"] || [])

    0..(count - 1)//1
    |> Enum.reduce(state, &given(&2, {:parameter, m.id, &1}, :any))
    |> enter(m, ctx)
  end

  defp enter(state, m, ctx),
    do:
      if(is_map_key(state.seen, m.id) or not entered?(m, ctx),
        do: state,
        else: visit(state, m.id)
      )

  defp entered?(m, ctx) do
    is_map_key(ctx.relevant, m.id) or (whole?(m) and of_interest?(ctx, m.attributes["returns"]))
  end

  defp visit(state, id),
    do: %{state | seen: Map.put(state.seen, id, true), queue: [id | state.queue]}

  # ---- The nodes of a method ----

  defp node(%{"kind" => "write", "class" => class, "field" => name} = n, m, state, ctx) do
    {values, state} = eval(n["value"], m, state, ctx, 0)
    given(state, {:field, Dispatch.field(ctx.index, class, name)["in"], name}, values)
  end

  defp node(%{"kind" => "return"} = n, m, state, ctx) do
    {values, state} = eval(n["value"], m, state, ctx, 0)
    given(state, {:result, m.id}, values)
  end

  defp node(%{"method" => key} = n, m, state, ctx) when is_map_key(ctx.index.functions, key) do
    called = ctx.index.functions[key]

    # What such a node hands on may all run.
    state = ran(state, {m.id, :handed}, n["handed"] || [])

    # A reference to a method of an object that is known is a call on it.
    n = if n["lambda"] == true and is_map_key(n, "on"), do: referred(n), else: n

    if n["lambda"] == true do
      created(n, called, m, state, ctx)
    else
      {targets, state} = targets(n, called, m, state, ctx, 0)
      Enum.reduce(targets, state, &pass(n, called, &1, m, &2, ctx))
    end
  end

  # A lambda that a call of a library is made on runs alone (`task.run()`).
  defp node(%{"handed" => [_ | _] = keys} = n, m, state, ctx) do
    {objects, state} = eval(n["on"], m, state, ctx, 0)
    lambdas = for {:lambda, key} <- List.wrap(objects), key in keys, do: key

    cond do
      objects == [] and not is_map_key(state.opened, {m.id, :handed}) ->
        blank(state, m, :handed)

      objects != [] and length(lambdas) == length(List.wrap(objects)) ->
        ran(state, {m.id, :handed}, lambdas)

      true ->
        ran(state, {m.id, :handed}, keys)
    end
  end

  defp node(_node, _m, state, _ctx), do: state

  defp referred(n), do: n |> Map.delete("lambda") |> Map.put("from", n["receives"] || [])

  # A lambda captures values, and runs with what its node says that it
  # receives, else with anything; a method reference runs on anything.
  defp created(n, body, m, state, ctx) do
    if Dispatch.lambda?(body) do
      static? = "static" in (body.attributes["access"] || [])
      captured = if static?, do: n["from"] || [], else: Enum.drop(n["from"] || [], 1)
      given = captured ++ (n["receives"] || [])
      {this, state} = eval(%{"this" => true}, m, state, ctx, 0)
      state = given(state, {:this, body.id}, this)
      count = length(body.attributes["parameters"] || [])

      0..(count - 1)//1
      |> Enum.reduce(state, &argument(given, &1, {body, m}, &2, ctx))
      |> enter(body, ctx)
    else
      Enum.reduce(
        [body | Map.get(ctx.index.implementations, body.id, [])],
        state,
        &unknown(&2, &1, ctx)
      )
    end
  end

  defp argument(from, i, {called, m}, state, ctx) do
    {values, state} = eval(Enum.at(from, i), m, state, ctx, 0)
    given(state, {:parameter, called.id, i}, values)
  end

  defp pass(n, called, {target, this}, m, state, ctx) do
    state =
      state
      |> given({:this, target.id}, this)
      |> ran({m.id, called.id}, [target.id])

    count = length(target.attributes["parameters"] || [])

    0..(count - 1)//1
    |> Enum.reduce(state, &argument(n["from"] || [], &1, {target, m}, &2, ctx))
    |> enter(target, ctx)
  end

  defp ran(state, call, methods) do
    methods = Map.new(methods, &{&1, true})
    %{state | to: Map.update(state.to, call, methods, &Map.merge(&1, methods))}
  end

  # The methods that a call runs, each with the objects that it runs on.
  defp targets(%{"kind" => "create", "class" => class}, called, _m, state, _ctx, _depth),
    do: {[{called, [{:new, class}]}], state}

  defp targets(n, called, m, state, ctx, depth) do
    on = if n["this"] == true or n["constructor"] == true, do: %{"this" => true}, else: n["on"]
    {objects, state} = eval(on, m, state, ctx, depth + 1)

    cond do
      n["dispatch"] != true -> {[{called, objects}], state}
      objects != [] -> dispatched(n, called, m, objects, state, ctx)
      state.opened[{m.id, called.id}] -> dispatched(n, called, m, :any, state, ctx)
      true -> {[], blank(state, m, called.id)}
    end
  end

  defp blank(state, m, call),
    do: %{state | blank: Map.update(state.blank, m.id, [call], &[call | &1])}

  defp dispatched(n, called, m, :any, state, ctx) do
    {this, state} = eval(%{"this" => true}, m, state, ctx, 0)
    beans = if this == :any, do: [], else: for({:class, key} <- this, do: key)

    known(state, {m.id, n, beans}, fn -> everyone(n, called, m, beans, ctx) end)
  end

  defp dispatched(n, called, m, objects, state, ctx) do
    by_key = Enum.group_by(objects, &class/1)
    keys = Map.keys(by_key)
    run = fn -> Dispatch.run_for(ctx.index, called, keys) end

    case known(state, {called.id, keys}, run) do
      {[], state} -> dispatched(n, called, m, :any, state, ctx)
      {found, state} -> {for({key, target} <- found, do: {target, by_key[key]}), state}
    end
  end

  # What the call runs whatever the entry is.
  defp everyone(n, called, m, beans, ctx) do
    targets =
      for key <- if(beans == [], do: [nil], else: beans),
          {class, target} <- Dispatch.targets(ctx.index, called, n, m, ctx.index.classes[key]),
          do: {target, if(class, do: [{:class, class.key}], else: :any)}

    if targets == [], do: [{called, :any}], else: targets
  end

  defp class({_kind, key}), do: key

  # ---- Values ----

  # The objects that a value can be; what the entry does not tell is what
  # the whole map does.
  defp eval(value, m, state, ctx, depth) do
    case seen(value, m, state, ctx, depth) do
      {:any, state} -> known(state, {m.id, value}, fn -> everywhere(value, m, ctx) end)
      found -> found
    end
  end

  defp known(state, key, fun) do
    case state.known do
      %{^key => found} ->
        {found, state}

      known ->
        found = fun.()
        {found, %{state | known: Map.put(known, key, found)}}
    end
  end

  defp everywhere(value, m, ctx) do
    case is_map(value) and not is_map_key(value, "this") and
           Dispatch.made_anywhere(ctx.index, m, value) do
      [_ | _] = keys ->
        for key <- Enum.uniq(keys),
            do: {if(is_map_key(ctx.index.classes, key), do: :class, else: :lambda), key}

      _ ->
        :any
    end
  end

  defp seen(_value, _m, state, _ctx, depth) when depth > @max_depth, do: {:any, state}
  defp seen(%{"constant" => _}, _m, state, _ctx, _depth), do: {[], state}
  defp seen(%{"this" => true}, m, state, _ctx, _depth), do: ask(state, {:this, m.id}, m)

  defp seen(%{"parameter" => i}, m, state, _ctx, _depth),
    do: ask(state, {:parameter, m.id, i}, m)

  defp seen(%{"one_of" => values}, m, state, ctx, depth) do
    Enum.reduce(values, {[], state}, fn value, {all, state} ->
      {found, state} = eval(value, m, state, ctx, depth + 1)
      {together(all, found), state}
    end)
  end

  defp seen(%{"field" => name, "of" => of}, m, state, ctx, depth) do
    {objects, state} = eval(of, m, state, ctx, depth + 1)
    in_field(objects, name, m, state, ctx)
  end

  defp seen(%{"node" => i}, m, state, ctx, depth) do
    case node_at(ctx.flows[m.id], i) do
      %{"kind" => "create", "class" => class} when is_map_key(ctx.index.classes, class) ->
        {[{:new, class}], state}

      %{"kind" => "call", "lambda" => true, "method" => key} ->
        {[{:lambda, key}], state}

      %{"objects" => values} ->
        seen(%{"one_of" => values}, m, state, ctx, depth + 1)

      %{"kind" => "call", "method" => key} = n when is_map_key(ctx.index.functions, key) ->
        {targets, state} = targets(n, ctx.index.functions[key], m, state, ctx, depth)
        results(targets, m, state, ctx)

      _ ->
        {:any, state}
    end
  end

  defp seen(_value, _m, state, _ctx, _depth), do: {:any, state}

  defp results(targets, m, state, ctx) do
    Enum.reduce(targets, {[], state}, fn {target, _this}, {all, state} ->
      {found, state} = ask(state, {:result, target.id}, m)
      {together(all, if(whole?(target) and entered?(target, ctx), do: found, else: :any)), state}
    end)
  end

  # What the code behind the entry stores in a field of objects that it
  # makes itself, if no other code can store something there.
  defp in_field([_ | _] = objects, name, m, state, ctx) do
    places =
      for {kind, class} <- objects do
        field = kind == :new && Dispatch.written_in_sight(ctx.index, class, name)
        if field && of_interest?(ctx, field["type"]), do: {:field, field["in"], name}
      end

    if nil in places do
      {:any, state}
    else
      Enum.reduce(places, {[], state}, fn place, {all, state} ->
        {found, state} = ask(state, place, m)
        {together(all, found), state}
      end)
    end
  end

  defp in_field(objects, _name, _m, state, _ctx), do: {objects, state}

  # What is known of a place so far; `m` looks again when it grows.
  defp ask(state, place, m) do
    asks = Map.update(state.asks, place, %{m.id => true}, &Map.put(&1, m.id, true))
    {Map.get(state.values, place, []), %{state | asks: asks}}
  end

  defp given(state, place, values) do
    old = Map.get(state.values, place, [])

    case together(old, values) do
      ^old ->
        state

      new ->
        again = for {id, _} <- Map.get(state.asks, place, %{}), id not in state.queue, do: id

        %{
          state
          | values: Map.put(state.values, place, new),
            queue: Enum.sort(again) ++ state.queue
        }
    end
  end

  defp together(:any, _), do: :any
  defp together(_, :any), do: :any

  defp together(a, b) do
    all = Enum.sort(Enum.uniq(a ++ b))
    if length(all) > @max_objects, do: :any, else: all
  end

  defp node_at(%{at: at}, i) when i < tuple_size(at), do: elem(at, i)
  defp node_at(_flow, _i), do: nil

  defp whole?(m), do: nodes(m) != [] and m.attributes["control_flow"]["truncated"] != true

  defp nodes(%Element{attributes: %{"control_flow" => %{"nodes" => nodes}}}) when is_list(nodes),
    do: nodes

  defp nodes(_element), do: []
end
