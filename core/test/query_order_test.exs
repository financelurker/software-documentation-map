# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCore.QueryOrderTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias SdmapCore.Query
  alias SdmapCore.Query.Index
  alias SdmapSdk.{Element, Link}
  alias SdmapSpec.Contract

  defp call(method, line, more \\ %{}),
    do: Map.merge(%{"kind" => "call", "method" => method, "line" => line}, more)

  defp flow(calls),
    do: %{"nodes" => [%{"kind" => "initial"}] ++ calls ++ [%{"kind" => "final"}], "edges" => []}

  ## Shop.place writes a, calls Stock.reserve (which writes c and sends on
  ## any Port), reads b, publishes the event E, writes `shared`, sends on
  ## the Port that the map proves to be a Post, and replies on the channel
  ## K. A listener of E writes `shared` and d, another one runs after the
  ## commit and writes `late`; the listener of K writes e.

  defp el(type, key, opts), do: Element.new(type, "app", key, opts)

  defp contract(type, technology, address) do
    el(type, Contract.key(technology, nil, address),
      name: address,
      attributes: %{
        "contract" => Contract.attribute(Contract.concept(type), technology, nil, address)
      }
    )
  end

  defp method(class, name, calls) do
    el("function", "o.#{class}##{name}()V",
      name: name,
      parent: el("unit", "o.#{class}", name: class).id,
      attributes: if(calls, do: %{"control_flow" => flow(calls)}, else: %{})
    )
  end

  defp map do
    classes = for c <- ~w(Shop Stock Listeners Port Post Other), do: el("unit", "o.#{c}", name: c)
    post = contract("operation", "http", "POST /orders")
    tables = Map.new(~w(a b c d e f g shared late), &{&1, contract("dataset", "sql", &1)})
    event = contract("channel", "spring_event", "E")
    reply = contract("channel", "kafka", "K")

    send = method("Port", "send", nil)
    reserve = method("Stock", "reserve", [call("jdbc", 20), call(send.key, 21)])
    on = method("Listeners", "on", [call("jdbc", 30), call("jdbc", 31)])
    later = method("Listeners", "after", [call("jdbc", 40)])
    on_reply = method("Listeners", "onReply", [call("jdbc", 50)])
    post_send = method("Post", "send", [call("jdbc", 60)])
    other_send = method("Other", "send", [call("jdbc", 70)])

    place =
      method("Shop", "place", [
        call("jdbc", 10),
        call(reserve.key, 11),
        call("jdbc", 12),
        call("events", 13),
        call("jdbc", 14),
        call(send.key, 15)
      ])

    uses = fn from, type, name, line ->
      Link.new(type, from.id, tables[name].id, %{"lines" => [line]})
    end

    links = [
      Link.new("exposes", place.id, post.id),
      Link.new("calls", place.id, reserve.id, %{"order" => 0}),
      # The map proves that this call reaches a Post.
      Link.new("calls", place.id, send.id, %{
        "order" => 1,
        "dispatch" => true,
        "sdmap.reaches" => [post_send.id]
      }),
      uses.(place, "writes", "a", 10),
      uses.(place, "reads", "b", 12),
      Link.new("publishes", place.id, event.id, %{"lines" => [13]}),
      uses.(place, "writes", "shared", 14),
      Link.new("publishes", place.id, reply.id),
      uses.(reserve, "writes", "c", 20),
      Link.new("calls", reserve.id, send.id, %{"order" => 0, "dispatch" => true}),
      Link.new("listens", on.id, event.id, %{"synchronous" => true}),
      uses.(on, "writes", "shared", 30),
      uses.(on, "writes", "d", 31),
      Link.new("listens", later.id, event.id, %{"phase" => "after_commit"}),
      uses.(later, "writes", "late", 40),
      Link.new("listens", on_reply.id, reply.id),
      uses.(on_reply, "writes", "e", 50),
      Link.new("implements", post_send.id, send.id),
      Link.new("implements", other_send.id, send.id),
      uses.(post_send, "writes", "f", 60),
      uses.(other_send, "writes", "g", 70)
    ]

    methods = [send, reserve, on, later, on_reply, post_send, other_send, place]
    {classes ++ [post, event, reply | Map.values(tables)] ++ methods, links}
  end

  defp flat(effects) do
    for e <- effects do
      through = if e.through, do: " behind #{e.through.name}", else: ""
      notes = Enum.reject([if(e.possible, do: "possible"), e.later], &is_nil/1)
      notes = if notes == [], do: "", else: " (#{Enum.join(notes, ", ")})"
      "#{e.link.type} #{e.element.name}#{through}#{notes}"
    end
  end

  test "impact: effects in the order of the code, each at its nearest place, with when it runs" do
    {elements, links} = map()
    {:ok, r} = Query.impact(elements, links, "POST /orders", [])

    assert flat(r.downstream) == [
             "writes a",
             "writes c",
             "writes g (possible)",
             # First found behind a call that may reach any Port, and sure
             # by the call that reaches a Post alone.
             "writes f",
             "reads b",
             "publishes E",
             # The listener that runs while the sender waits comes first.
             "writes d behind E",
             "writes late behind E (after_commit)",
             # The listener writes it first, the method itself nearer.
             "writes shared",
             "publishes K",
             "writes e behind K (asynchronous)"
           ]

    assert Enum.find(r.downstream, &(&1.element.name == "shared")).via |> Enum.map(& &1.name) ==
             ["on", "place"]

    # Behind E, the listener writes `shared` too, before `d`.
    assert [%{through: %{name: "E"}, possible: false, before: 6} = again] = r.repeated
    assert {again.link.type, again.element.name} == {"writes", "shared"}
    assert Enum.map(again.via, & &1.name) == ["on"]

    # From the message itself, nothing waits for its listeners.
    {:ok, r} = Query.impact(elements, links, "spring_event - E", [])
    assert flat(r.downstream) == ["writes shared", "writes d", "writes late"]
    assert r.repeated == []
  end

  test "impact: what a listener does while the sender waits is not later, whatever another does" do
    # Both listeners of E write t and call Work.run, which writes u. The
    # one that runs later has the first key or the second.
    for attributes <- [%{}, %{"phase" => "after_commit"}], [now, later] <- [~w(B A), ~w(A B)] do
      units = for c <- ["Shop", "Work", now, later], do: el("unit", "o.#{c}", name: c)
      start = contract("operation", "http", "GET /both")
      event = contract("channel", "spring_event", "E")
      [t, u] = for name <- ~w(t u), do: contract("dataset", "sql", name)
      send = method("Shop", "send", [call("events", 10)])
      run = method("Work", "run", [call("jdbc", 30)])
      on = for c <- [now, later], do: method(c, "on", [call("jdbc", 20), call(run.key, 21)])

      heard =
        for {m, a} <- Enum.zip(on, [%{"synchronous" => true}, attributes]),
            link <- [
              Link.new("listens", m.id, event.id, a),
              Link.new("writes", m.id, t.id, %{"lines" => [20]}),
              Link.new("calls", m.id, run.id, %{"order" => 0})
            ],
            do: link

      links = [
        Link.new("exposes", send.id, start.id),
        Link.new("publishes", send.id, event.id, %{"lines" => [10]}),
        Link.new("writes", run.id, u.id, %{"lines" => [30]}) | heard
      ]

      elements = units ++ [start, event, t, u, send, run | on]
      {:ok, r} = Query.impact(elements, links, "GET /both", [])

      assert flat(r.downstream) == ["publishes E", "writes t behind E", "writes u behind E"]
      # Both make it: the one that runs while the sender waits first.
      assert Enum.map(Enum.at(r.downstream, 1).via, & &1.id) == Enum.map(on, & &1.id)
    end
  end

  defp steps({:ok, _start, page}),
    do: for(s <- page.items, do: {s.depth, s.link.type, s.element.name})

  test "chain: the steps of a method in the order of its code, with and without abstractions" do
    {elements, links} = map()
    place = Enum.find(elements, &(&1.name == "place"))
    plain = Query.chain(elements, links, place.key, depth: 1)

    assert steps(plain) == [
             {1, "writes", "a"},
             {1, "calls", "reserve"},
             {1, "publishes", "E"},
             {1, "writes", "shared"},
             {1, "calls", "send"},
             {1, "calls", "send"},
             {1, "publishes", "K"}
           ]

    abstract = Query.chain(elements, links, "POST /orders", abstract: fn _id -> nil end, depth: 2)

    assert for({2, type, name} <- steps(abstract), do: {type, name}) == [
             {"writes", "a"},
             {"writes", "c"},
             {"writes", "g"},
             {"writes", "f"},
             {"reads", "b"},
             {"publishes", "E"},
             {"writes", "shared"},
             {"writes", "f"},
             {"publishes", "K"}
           ]

    index = Index.new(elements, links)

    try do
      assert Query.chain(index, [], place.key, depth: 1) == plain

      assert Query.chain(index, [], "POST /orders", abstract: fn _id -> nil end, depth: 2) ==
               abstract
    after
      Index.delete(index)
    end
  end

  property "impact and chain do not depend on the order of elements and links" do
    {elements, links} = map()
    {:ok, impact} = Query.impact(elements, links, "POST /orders", [])
    chain = Query.chain(elements, links, "POST /orders", depth: 4)

    check all(
            es <- StreamData.constant(elements) |> StreamData.map(&Enum.shuffle/1),
            ls <- StreamData.constant(links) |> StreamData.map(&Enum.shuffle/1),
            max_runs: 20
          ) do
      assert Query.impact(es, ls, "POST /orders", []) == {:ok, impact}
      assert Query.chain(es, ls, "POST /orders", depth: 4) == chain
    end
  end

  ## Random code: the methods m0 to m4 do their steps line by line: write
  ## a table, publish an event, call a method, or call a port, which m3 or
  ## m4 or both implement. Methods listen to the events, and code `aI` that
  ## writes its own table may run before or after mI, or round it, with
  ## another table (`tzI`) once mI has run.

  defp code do
    some = &map(list_of(&1, &2), fn found -> Enum.uniq(found) end)

    step =
      one_of([
        tuple({constant(:write), integer(0..2)}),
        tuple({constant(:publish), integer(0..1)}),
        tuple({constant(:call), integer(0..4)}),
        tuple({constant(:port), integer(0..1)})
      ])

    fixed_map(%{
      steps: list_of(some.(step, max_length: 4), length: 5),
      listeners: list_of(some.(integer(0..4), max_length: 2), length: 2),
      implementers: list_of(some.(integer(3..4), length: 2), length: 2),
      proven: boolean(),
      advice: list_of(member_of([nil, "before", "after", "around"]), length: 3)
    })
  end

  defp table(name), do: contract("dataset", "sql", name)
  defp code_of(kind, i, calls), do: method(String.upcase(kind), "#{kind}#{i}", calls)

  defp target({:write, t}), do: table("t#{t}")
  defp target({:publish, e}), do: contract("channel", "spring_event", "e#{e}")
  defp target({:call, i}), do: code_of("m", i, nil)
  defp target({:port, p}), do: code_of("p", p, nil)

  defp type(step), do: Map.get(%{write: "writes", publish: "publishes"}, elem(step, 0), "calls")

  defp step_attributes({:port, p}, line, code) do
    ids = for j <- Enum.at(code.implementers, p), do: target({:call, j}).id
    reaches = if code.proven, do: %{"sdmap.reaches" => Enum.sort(ids)}, else: %{}
    Map.merge(reaches, %{"dispatch" => true, "lines" => [line]})
  end

  defp step_attributes(_step, line, _code), do: %{"lines" => [line]}

  defp code_map(code) do
    start = contract("operation", "http", "GET /start")
    lines = for steps <- code.steps, do: Enum.with_index(steps, 1)

    methods =
      for {steps, i} <- Enum.with_index(lines),
          do: code_of("m", i, for({step, line} <- steps, do: call(target(step).key, line)))

    steps =
      for {steps, m} <- Enum.zip(lines, methods),
          {step, line} <- steps,
          do: Link.new(type(step), m.id, target(step).id, step_attributes(step, line, code))

    implements =
      for {js, p} <- Enum.with_index(code.implementers),
          j <- js,
          do: Link.new("implements", target({:call, j}).id, target({:port, p}).id)

    listens =
      for {js, e} <- Enum.with_index(code.listeners), j <- js do
        attributes = %{"synchronous" => rem(j, 2) == 0}
        Link.new("listens", target({:call, j}).id, target({:publish, e}).id, attributes)
      end

    advice = for {phase, i} <- Enum.with_index(code.advice), phase != nil, do: advice_of(phase, i)

    targets =
      for({kind, last} <- [write: 2, publish: 1, port: 1], i <- 0..last, do: target({kind, i}))

    {[el("unit", "o.M", name: "M"), start | methods] ++
       targets ++ Enum.flat_map(advice, &elem(&1, 0)),
     [Link.new("exposes", hd(methods).id, start.id) | steps] ++
       implements ++ listens ++ Enum.flat_map(advice, &elem(&1, 1))}
  end

  # The code `aI` with its tables, and its links.
  defp advice_of(phase, i) do
    code = code_of("a", i, for({name, line} <- [w: 1, go: 2, w: 3], do: call(name, line)))
    goes_on = [%{"kind" => "proceed", "layer" => "l", "nodes" => [2]}]
    code = if phase == "around", do: put_in(code.attributes["steps"], goes_on), else: code
    own = for {n, line} <- written(phase), do: {table("#{n}#{i}"), %{"lines" => [line]}}
    runs = Link.new("intercepts", code.id, target({:call, i}).id, %{"phase" => phase})

    {[code | Enum.map(own, &elem(&1, 0))],
     [runs | for({t, lines} <- own, do: Link.new("writes", code.id, t.id, lines))]}
  end

  defp written("around"), do: [{"ta", 1}, {"tz", 3}]
  defp written(_phase), do: [{"ta", 1}]

  # Every effect as often as a way without a loop leads to it, in the
  # order of the code: `{effect, method, at}`. `around`: the same for the
  # code that runs before or after the method. Where a method calls itself
  # again, the code round it has not come to its end: that follows once.
  defp ways(code, i, way, at, around \\ nil) do
    {first, last} = code |> advice(i, around || at) |> Enum.split(before(code, i))
    again = i in way and Enum.at(code.advice, i) == "around"
    first ++ own(code, i, way, at) ++ if(again, do: [], else: last)
  end

  defp own(code, i, way, at) do
    steps = if i in way, do: [], else: Enum.at(code.steps, i)
    Enum.flat_map(steps, &along(&1, code, i, [i | way], at))
  end

  defp before(code, i), do: if(Enum.at(code.advice, i) == "after", do: 0, else: 1)

  defp advice(code, i, at) do
    phase = Enum.at(code.advice, i)

    for {n, _line} <- if(phase, do: written(phase), else: []),
        do: {"writes #{n}#{i}", "a#{i}", at}
  end

  defp along({:write, t}, _code, i, _way, at), do: [{"writes t#{t}", "m#{i}", at}]
  defp along({:call, j}, code, _i, way, at), do: ways(code, j, way, at)

  defp along({:port, p}, code, _i, way, at) do
    js = code.implementers |> Enum.at(p) |> Enum.sort()
    at = %{at | sure: at.sure and code.proven and length(js) == 1}
    Enum.flat_map(js, &ways(code, &1, way, at))
  end

  defp along({:publish, e}, code, i, way, at) do
    event = "e#{e}"
    listeners = if event in way, do: [], else: code.listeners |> Enum.at(e) |> Enum.sort()
    # Those that run while the sender waits come first.
    listeners = Enum.sort_by(listeners, &rem(&1, 2))
    behind = %{at | depth: at.depth + 1, behind: event, later: nil}

    heard =
      for j <- listeners do
        later = if rem(j, 2) == 1, do: "asynchronous"
        ways(code, j, [event | way], %{behind | later: later}, behind)
      end

    [{"publishes #{event}", "m#{i}", at} | List.flatten(heard)]
  end

  # What the code right behind an event makes, without the order:
  # `{effect, method}`, with `sure` only along calls that reach one method.
  defp behind(code, e, sure),
    do: code.listeners |> Enum.at(e) |> reach(code, [], sure) |> Enum.uniq()

  defp reach([], _code, _seen, _sure), do: []

  defp reach([i | rest], code, seen, sure) do
    steps = if i in seen, do: [], else: Enum.at(code.steps, i)
    own = for {kind, n} <- steps, kind in [:write, :publish], do: {kind, n, "m#{i}"}

    next =
      Enum.flat_map(steps, fn
        {:call, j} -> [j]
        {:port, p} -> implementers(code, p, sure)
        _effect -> []
      end)

    made = for {kind, n, m} <- own, do: {"#{type({kind, n})} #{target({kind, n}).name}", m}
    around = for {effect, m, nil} <- advice(code, i, nil), i not in seen, do: {effect, m}
    around ++ made ++ reach(next ++ rest, code, [i | seen], sure)
  end

  defp implementers(code, p, sure) do
    js = Enum.at(code.implementers, p)
    if sure and not (code.proven and length(js) == 1), do: [], else: js
  end

  test "impact: an effect is repeated behind each other contract whose code makes it too" do
    code = %{
      # m0 publishes e0 and e1; m1 and m3 hear e0, m2 hears e1; all three
      # call m4, which writes t0.
      steps: [[publish: 0, publish: 1], [call: 4], [call: 4], [call: 4], [write: 0]],
      listeners: [[1, 3], [2]],
      implementers: [[3], [4]],
      proven: false,
      advice: [nil, nil, nil]
    }

    {elements, links} = code_map(code)
    {:ok, r} = Query.impact(elements, links, "GET /start", [])

    assert flat(r.downstream) ==
             ["publishes e0", "writes t0 behind e0 (asynchronous)", "publishes e1"]

    # Not for the second listener of e0, but behind e1, where the search
    # had been at m4 already.
    assert [%{through: %{name: "e1"}, element: %{name: "t0"}, possible: false, before: 3} = again] =
             r.repeated

    assert Enum.map(again.via, & &1.name) == ["m4"]
  end

  property "impact gives each effect as a search of every way does" do
    check all(code <- code(), unit? <- boolean(), max_runs: 300) do
      {elements, links} = code_map(code)
      question = if unit?, do: "unit:o.M", else: "GET /start"
      {:ok, r} = Query.impact(elements, Enum.shuffle(links), question, [])
      at = %{depth: 0, behind: nil, later: nil, sure: true}

      all = Enum.flat_map(if(unit?, do: 0..4, else: [0]), &ways(code, &1, [], at))

      expected =
        for {effect, ways} <- Enum.group_by(all, &elem(&1, 0)) do
          {_, _, nearest} = Enum.min_by(ways, &elem(&1, 2).depth)
          place = Enum.find_index(all, &match?({^effect, _, ^nearest}, &1))
          via = ways |> Enum.map(&elem(&1, 1)) |> Enum.uniq()
          sure = Enum.any?(ways, &elem(&1, 2).sure)
          {place, {effect, via, nearest.behind, nearest.later, not sure}}
        end

      assert for(
               e <- r.downstream,
               do:
                 {"#{e.link.type} #{e.element.name}", Enum.map(e.via, & &1.name),
                  e.through && e.through.name, e.later, e.possible}
             ) == expected |> Enum.sort() |> Enum.map(&elem(&1, 1))

      # The methods are those of the map, with their control flow.
      assert Enum.all?(r.downstream, &(&1.via -- elements == []))

      # Repeated: what the code right behind an event makes that stands
      # elsewhere, in the order of the code.
      placed = Map.new(r.downstream, &{"#{&1.link.type} #{&1.element.name}", &1})

      again =
        for {"publishes e" <> e = event, %{possible: possible}} <- placed,
            sure = behind(code, String.to_integer(e), true),
            {effect, ms} <- Enum.group_by(behind(code, String.to_integer(e), false), &elem(&1, 0)),
            %{through: through} <- [placed[effect]],
            through == nil or "publishes #{through.name}" != event do
          methods = ms |> Enum.map(&elem(&1, 1)) |> Enum.sort()
          {effect, "e" <> e, methods, possible or not List.keymember?(sure, effect, 0)}
        end

      assert r.repeated
             |> Enum.map(fn x ->
               methods = x.via |> Enum.map(& &1.name) |> Enum.sort()
               {"#{x.link.type} #{x.element.name}", x.through.name, methods, x.possible}
             end)
             |> Enum.sort() == Enum.sort(again)

      assert Enum.map(r.repeated, & &1.before) == Enum.sort(Enum.map(r.repeated, & &1.before))
    end
  end
end
