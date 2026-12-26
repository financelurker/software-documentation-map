# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapUml.SequenceAspectsTest do
  use ExUnit.Case, async: true

  import SdmapUml.TestHelper

  alias SdmapSdk.{Aspect, Link}
  alias SdmapUml.Sequence

  # POST /orders reaches Controller.handle, which calls Service.place.
  # place calls check in its own class and Mailer.send. A servlet filter
  # and a handler interceptor (preHandle, afterCompletion) intercept the
  # operation; transactions intercept the class Service; Audit.audit,
  # which calls Log.write, runs after place returns; send runs
  # asynchronously.
  defp shop do
    artifact = element("artifact", "app.jar", name: "app")
    pkg = element("namespace", "p", parent: artifact.id)
    class = fn name -> element("unit", "p." <> name, name: name, parent: pkg.id) end

    [controller, service, mailer, filter, interceptor, audit, log] =
      Enum.map(~w(Controller Service Mailer Filter Interceptor Audit Log), class)

    m = fn class, name ->
      element("function", "#{class.key}##{name}()", name: "#{name}()", parent: class.id)
    end

    handle = m.(controller, "handle")
    place = m.(service, "place")
    check = m.(service, "check")
    send = m.(mailer, "send")
    do_filter = m.(filter, "doFilter")
    pre = m.(interceptor, "preHandle")
    done = m.(interceptor, "afterCompletion")
    audit_m = m.(audit, "audit")
    write = m.(log, "write")

    endpoint =
      element("operation", "http - POST /orders", name: "POST /orders", parent: artifact.id)

    framework =
      Aspect.framework_interceptors(
        artifact,
        [
          %{
            framework: "spring",
            concern: "transaction",
            name: "Transactions",
            mechanism: "proxy"
          },
          %{framework: "spring", concern: "async", name: "Async", mechanism: "proxy"}
        ],
        %{}
      )

    pipeline = fn from, phase, stage, order ->
      Aspect.intercepts(from.id, endpoint.id,
        side: "in",
        phase: phase,
        mechanism: "pipeline",
        binding: "global",
        stage: stage,
        order: order
      )
    end

    links = [
      Link.new("exposes", handle.id, endpoint.id),
      Link.new("calls", handle.id, place.id, %{"order" => 0}),
      Link.new("calls", place.id, check.id, %{"order" => 0}),
      Link.new("calls", place.id, send.id, %{"order" => 1}),
      Link.new("calls", audit_m.id, write.id, %{"order" => 0}),
      pipeline.(pre, "before", "dispatch", 1),
      pipeline.(done, "after", "dispatch", 1),
      pipeline.(do_filter, "around", "transport", 100),
      Aspect.intercepts(Aspect.id(artifact, "spring", "transaction"), service.id,
        phase: "around",
        mechanism: "proxy",
        binding: "annotation",
        stage: "invocation"
      ),
      Aspect.intercepts(audit_m.id, place.id,
        phase: "after_returning",
        mechanism: "proxy",
        binding: "pattern",
        pattern: "execution(* p.Service.place(..))",
        stage: "invocation",
        order: 2
      ),
      Aspect.intercepts(Aspect.id(artifact, "spring", "async"), send.id,
        phase: "around",
        mechanism: "proxy",
        binding: "annotation",
        stage: "invocation"
      )
    ]

    elements =
      [artifact, pkg, controller, service, mailer, filter, interceptor, audit, log] ++
        [handle, place, check, send, do_filter, pre, done, audit_m, write, endpoint | framework]

    {elements, links}
  end

  defp diagram(elements, links, depth) do
    by_id = Map.new(elements, &{&1.id, &1})
    [entry] = Sequence.entry_points(elements, links)

    text =
      Sequence.mermaid(
        entry,
        depth,
        by_id,
        Sequence.calls(links),
        %{},
        %{},
        %{},
        Sequence.aspects(elements, links)
      )

    {entry, by_id, text}
  end

  defp body(text) do
    text
    |> String.split("\n", trim: true)
    |> Enum.map(&String.trim/1)
    |> Enum.drop_while(&(not String.starts_with?(&1, "participant")))
    |> Enum.reject(&String.starts_with?(&1, "participant"))
  end

  test "frames nest from the outside in, by stage, round calls and the whole diagram" do
    {elements, links} = shop()
    {_, _, text} = diagram(elements, links, 2)

    assert text =~
             "participant p0 as POST /orders\n  participant p1 as Controller\n" <>
               "  participant p2 as Filter\n  participant p3 as Interceptor\n" <>
               "  participant p4 as Service\n  participant p5 as Mailer\n" <>
               "  participant p6 as Audit\n  participant p7 as Log\n"

    # Transactions have no order, and the call of check within Service
    # passes no proxy, so it has no frame. Transactions have no order, so
    # they are inside the audit (order 2).
    assert body(text) == [
             "rect rgba(127, 127, 127, 0.12)",
             "Note over p0,p1: Filter.doFilter around",
             "p0->>p2: doFilter#40;#41;",
             "rect rgba(127, 127, 127, 0.12)",
             "Note over p0,p1: Interceptor preHandle before #183; afterCompletion after",
             "p0->>p3: preHandle#40;#41;",
             "p0->>p1: handle#40;#41;",
             "rect rgba(127, 127, 127, 0.12)",
             "Note over p1,p4: Audit.audit after_returning #183; " <>
               "execution#40;#42; p.Service.place#40;..#41;#41;",
             "rect rgba(127, 127, 127, 0.12)",
             "Note over p1,p4: «transaction» around",
             "p1->>p4: place#40;#41;",
             "p4->>p4: check#40;#41;",
             "rect rgba(127, 127, 127, 0.12)",
             "Note over p4,p5: «async» around",
             "p4-)p5: send#40;#41;",
             "end",
             "end",
             "p1->>p6: audit#40;#41;",
             "p6->>p7: write#40;#41;",
             "end",
             "p0->>p3: afterCompletion#40;#41;",
             "end",
             "end"
           ]
  end

  test "a cut keeps the frames, the order of links does not matter" do
    {elements, links} = shop()
    {entry, by_id, text} = diagram(elements, links, 1)
    {_, _, again} = diagram(Enum.reverse(elements), Enum.reverse(links), 1)
    assert again == text

    lines = body(text)
    assert Enum.count(lines, &(&1 == "end")) == 4
    assert "p1->>p4: place#40;#41;" in lines
    refute Enum.any?(lines, &(&1 =~ "check" or &1 =~ "write"))

    methods =
      Sequence.methods(
        entry,
        1,
        by_id,
        Sequence.calls(links),
        %{},
        %{},
        %{},
        Sequence.aspects(elements, links)
      )

    assert Enum.map(methods, & &1.name) ==
             ["handle()", "doFilter()", "preHandle()", "place()", "audit()", "afterCompletion()"]
  end

  # Shop.order requests the gRPC operation Get through the channel
  # "orders": the channel's client interceptor Tracing.interceptCall and
  # Metrics.count, which intercepts the operation as it leaves code
  # (side "out"), frame the request, the client's outside.
  defp client_call do
    artifact = element("artifact", "app.jar", name: "app")
    pkg = element("namespace", "p", parent: artifact.id)
    class = fn name -> element("unit", "p." <> name, name: name, parent: pkg.id) end
    [shop, tracing, metrics] = Enum.map(~w(Shop Tracing Metrics), class)

    m = fn class, name ->
      element("function", "#{class.key}##{name}()", name: "#{name}()", parent: class.id)
    end

    order = m.(shop, "order")
    intercept = m.(tracing, "interceptCall")
    count = m.(metrics, "count")
    channel = element("component", "grpc channel orders", name: "orders", parent: artifact.id)
    get = element("operation", "grpc Orders/Get", name: "Orders/Get", parent: artifact.id)
    endpoint = element("operation", "http - POST /buy", name: "POST /buy", parent: artifact.id)

    links = [
      Link.new("exposes", order.id, endpoint.id),
      Link.new("requests", order.id, get.id, %{"clients" => [channel.id]}),
      Aspect.intercepts(count.id, get.id,
        side: "out",
        phase: "before",
        mechanism: "pipeline",
        binding: "global",
        stage: "transport"
      ),
      Aspect.intercepts(intercept.id, channel.id,
        phase: "around",
        mechanism: "pipeline",
        binding: "registration",
        stage: "invocation"
      )
    ]

    elements = [
      artifact,
      pkg,
      shop,
      tracing,
      metrics,
      order,
      intercept,
      count,
      channel,
      get,
      endpoint
    ]

    {elements, links}
  end

  test "a request that leaves code is framed by its client's interceptors, then the contract's" do
    {elements, links} = client_call()
    by_id = Map.new(elements, &{&1.id, &1})
    [entry] = Sequence.entry_points(elements, links)

    diagram = fn elements, links ->
      Sequence.mermaid(
        entry,
        2,
        by_id,
        Sequence.calls(links),
        Sequence.crossings(elements, links),
        %{},
        %{},
        Sequence.aspects(elements, links)
      )
    end

    text = diagram.(elements, links)
    assert diagram.(Enum.reverse(elements), Enum.reverse(links)) == text

    assert body(text) == [
             "p0->>p1: order#40;#41;",
             "rect rgba(127, 127, 127, 0.12)",
             "Note over p1,p4: Tracing.interceptCall around",
             "p1->>p2: interceptCall#40;#41;",
             "rect rgba(127, 127, 127, 0.12)",
             "Note over p1,p4: Metrics.count before",
             "p1->>p3: count#40;#41;",
             "p1->>p4: Orders/Get",
             "end",
             "end"
           ]

    plain = Enum.map(links, &%{&1 | attributes: Map.delete(&1.attributes, "clients")})
    lines = body(diagram.(elements, plain))
    refute Enum.any?(lines, &(&1 =~ "interceptCall"))
    assert "Note over p1,p3: Metrics.count before" in lines
  end

  test "a call that what intercepts it does not let run says so, and has no calls" do
    {elements, links} = shop()

    text = fn proceeds ->
      links =
        for l <- links do
          if l.attributes["phase"] == "around" and l.attributes["binding"] == "annotation",
            do: %{l | attributes: Map.put(l.attributes, "proceeds", proceeds)},
            else: l
        end

      {_, _, text} = diagram(elements, links, 3)
      text
    end

    assert text.("possible") =~ "place#40;#41; #40;possible#41;"
    assert text.("possible") =~ "check#40;#41;"
    assert text.("never") =~ "place#40;#41; #40;never runs#41;"
    refute text.("never") =~ "check#40;#41;"
  end

  test "what code does after it goes on to the call comes behind the call" do
    {elements, links} = shop()
    [log] = for %{key: "p.Log"} = e <- elements, do: e
    [filter] = for %{key: "p.Filter#doFilter()"} = e <- elements, do: e

    method = fn name, nodes, at ->
      calls = for key <- nodes, do: %{"kind" => "call", "method" => key}

      element("function", "p.Log##{name}()",
        name: "#{name}()",
        parent: log.id,
        attributes: %{
          "control_flow" => %{"nodes" => [%{"kind" => "initial"} | calls], "edges" => []},
          "steps" => for(i <- at, do: %{"kind" => "proceed", "layer" => "x", "nodes" => [i]})
        }
      )
    end

    # doFilter calls open, helper, which goes on, and close; goes on again.
    open = method.("open", [], [])
    close = method.("close", [], [])
    helper = method.("helper", ["p.Log#close()", "chain.next()", "p.Log#open()"], [2])
    keys = ["p.Log#open()", "p.Log#helper()", "p.Log#close()", "chain.next()"]
    round = %{filter | attributes: method.("x", keys, [2, 4]).attributes}

    calls =
      for {from, tos} <- [{round, [open, helper, close]}, {helper, [close, open]}],
          {to, i} <- Enum.with_index(tos),
          do: Link.new("calls", from.id, to.id, %{"order" => i})

    elements = [open, close, helper, round | List.delete(elements, filter)]
    {_, _, text} = diagram(elements, calls ++ links, 3)

    names =
      for line <- body(text),
          [_, name] <- [Regex.run(~r/: (doFilter|open|close|helper|handle|place)#40;#41;$/, line)],
          do: name

    assert names == ~w(doFilter open helper close handle place open close)

    # Lifelines come in the order of the messages, and nothing is left of
    # the place in a diagram where nothing is intercepted.
    refute text =~ "proceed"
  end

  test "a call on an injected object of the same class passes the proxy" do
    {elements, links} = shop()
    [service, place, check] = for n <- ["Service", "place()", "check()"], do: named(elements, n)

    injects =
      Link.new("injects", service.id, service.id, %{
        "points" => [%{"field" => "self", "beans" => [service.key]}]
      })

    frames = fn objects ->
      nodes = for on <- objects, do: %{"kind" => "call", "method" => check.key, "on" => on}
      flow = %{"control_flow" => %{"nodes" => [%{"kind" => "initial"} | nodes]}}
      place = %{place | attributes: flow}
      elements = [place | List.delete(elements, named(elements, "place()"))]
      {_, _, text} = diagram(elements, [injects | links], 3)
      for line <- body(text), line =~ "transaction", do: line =~ "possible"
    end

    this = %{"this" => true}
    self = %{"field" => "self", "of" => this}
    # The transaction round place, and the one round check.
    assert frames.([this]) == [false]
    assert frames.([self]) == [false, false]
    assert frames.([self, this]) == [false, true]
  end

  test "a frame names the classes it holds for, and is possible for unknown objects" do
    {elements, links} = shop()
    [handle, audit] = for n <- ["handle()", "audit()"], do: named(elements, n)
    scope = %{"objects" => ~w(p.A p.B p.C p.D)}
    link = Aspect.intercepts(audit.id, handle.id, phase: "before", scope: scope)

    frames = fn beans ->
      links =
        for l <- links do
          if l.type == "exposes", do: %{l | attributes: %{"beans" => beans}}, else: l
        end

      {_, _, text} = diagram(elements, [link | links], 1)
      for line <- body(text), line =~ "on objects of", do: line
    end

    assert [frame] = frames.(["p.A"])
    assert frame =~ "Audit.audit"
    assert frame =~ "on objects of A, B, C, 1 more"
    refute frame =~ "possible"
    assert [frame] = frames.(["p.A", "p.E"])
    assert frame =~ "Audit.audit #40;possible#41;"
    assert frames.(["p.E"]) == []
  end

  defp named(elements, name), do: Enum.find(elements, &(&1.name == name))

  test "a call that code makes before and after it goes on is there twice" do
    element = &element("function", "p.A##{&1}()", name: "#{&1}()", attributes: &2)
    [a, b, c] = for name <- ~w(a b c), do: element.(name, %{})

    nodes =
      for key <- [nil, a.key, b.key, "go", c.key, a.key], do: %{"kind" => "call", "method" => key}

    round =
      element.("round", %{
        "control_flow" => %{"nodes" => nodes, "edges" => []},
        "steps" => [%{"kind" => "proceed", "layer" => "x", "nodes" => [3]}]
      })

    links =
      for {to, i} <- [{a, 1}, {b, 2}, {c, 3}],
          do: Link.new("calls", round.id, to.id, %{"order" => i})

    calls = Sequence.calls(links)[round.id]
    proceeds = Sequence.proceeds([a, b, c, round], links)

    assert Sequence.with_proceed(calls, proceeds[round.id]) ==
             [a.id, b.id, :proceed, c.id, {:again, a.id}]

    assert Sequence.with_proceed(calls, nil) == calls

    sides = for l <- links, do: Sequence.sides(proceeds[round.id], l)
    assert sides == [[:ahead, :behind], [:ahead], [:behind]]
  end

  test "without aspects there are no frames" do
    {elements, links} = shop()
    by_id = Map.new(elements, &{&1.id, &1})
    [entry] = Sequence.entry_points(elements, links)
    text = Sequence.mermaid(entry, 2, by_id, Sequence.calls(links))
    refute text =~ "rect"
    assert Sequence.aspects(elements, Enum.reject(links, &(&1.type == "intercepts"))) == nil
  end
end
