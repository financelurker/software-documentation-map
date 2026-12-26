# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapWebmap.Activity.AspectsTest do
  use ExUnit.Case, async: true

  alias SdmapSdk.{Aspect, Element, Link}
  alias SdmapWebmap.Activity.Aspects

  # An artifact with a class Service (methods run and helper) in a
  # package, an operation that run exposes, a framework interceptor for
  # transactions and a filter of the application.
  setup do
    artifact = Element.new("artifact", "app", "app", name: "app")
    package = Element.new("namespace", "app", "com.shop", name: "com.shop", parent: artifact.id)
    class = Element.new("unit", "app", "com.shop.Service", name: "Service", parent: package.id)

    run =
      Element.new("function", "app", "com.shop.Service#run()V", name: "run()", parent: class.id)

    helper =
      Element.new("function", "app", "com.shop.Service#helper()V",
        name: "helper()",
        parent: class.id
      )

    filter_class =
      Element.new("unit", "app", "com.shop.Filter", name: "Filter", parent: package.id)

    filter =
      Element.new("function", "app", "com.shop.Filter#doFilter()V",
        name: "doFilter()",
        parent: filter_class.id
      )

    operation = Element.new("operation", "app", "GET /run", name: "GET /run", parent: artifact.id)

    framework =
      Aspect.framework_interceptors(
        artifact,
        [
          %{framework: "spring", concern: "transaction", name: "Transactions", mechanism: "proxy"}
        ],
        %{}
      )

    elements = [
      artifact,
      package,
      class,
      run,
      helper,
      filter_class,
      filter,
      operation | framework
    ]

    by_id = Map.new(elements, &{&1.id, &1})

    %{
      by_id: by_id,
      class: class,
      run: run,
      helper: helper,
      filter: filter,
      operation: operation,
      tx: Aspect.id(artifact, "spring", "transaction"),
      exposes: Link.new("exposes", run.id, operation.id)
    }
  end

  test "a map without intercepts links has no frames", c do
    index = Aspects.index([c.exposes], c.by_id)

    assert index == %{
             methods: %{},
             contracts: %{},
             offered: %{},
             callbacks: %{},
             leaving: %{},
             intercepted: %{},
             object: index.object
           }

    assert Aspects.own(index, c.run.id) == []
  end

  test "a link to a class frames each of its methods", c do
    tx =
      Aspect.intercepts(c.tx, c.class.id,
        phase: "around",
        mechanism: "proxy",
        binding: "annotation",
        settings: %{"transaction" => %{"propagation" => "requires_new"}}
      )

    index = Aspects.index([tx], c.by_id)
    frame = ["«transaction»", "framework", "around · propagation requires_new"]
    assert Aspects.own(index, c.run.id) == [frame]
    assert Aspects.own(index, c.helper.id) == [frame]
    assert Aspects.own(index, c.filter.id) == []
  end

  test "a scoped link to a package frames only the methods of matching classes", c do
    package = c.by_id[c.class.parent]
    bean = Element.new("component", "app", "Service", attributes: %{"framework" => "spring"})
    by_id = Map.put(c.by_id, bean.id, bean)

    advice =
      Aspect.intercepts(c.filter.id, package.id,
        phase: "around",
        mechanism: "proxy",
        binding: "pattern",
        pattern: "execution(* com.shop..*(..))",
        scope: %{"represented_by" => %{"framework" => "spring"}}
      )

    index = Aspects.index([advice, Link.new("represents", bean.id, c.class.id)], by_id)
    frame = ["Filter.doFilter", "code", "around · execution(* com.shop..*(..))"]

    # Service is a Spring bean, Filter is not.
    assert Aspects.own(index, c.run.id) == [frame]
    assert Aspects.own(index, c.filter.id) == []
  end

  test "a call that leaves code is framed by its client's interceptors, then its contract's", c do
    artifact = c.by_id[c.by_id[c.class.parent].parent]

    channel =
      Element.new("component", "app", "grpc channel orders", name: "orders", parent: artifact.id)

    get =
      Element.new("operation", "app", "grpc Orders/Get", name: "Orders/Get", parent: artifact.id)

    by_id = c.by_id |> Map.put(channel.id, channel) |> Map.put(get.id, get)

    links = [
      Link.new("requests", c.run.id, get.id, %{"clients" => [channel.id]}),
      Link.new("requests", c.helper.id, get.id),
      Aspect.intercepts(c.filter.id, get.id,
        side: "out",
        phase: "before",
        mechanism: "pipeline",
        binding: "global",
        stage: "transport"
      ),
      Aspect.intercepts(c.tx, channel.id,
        phase: "around",
        mechanism: "pipeline",
        binding: "registration",
        stage: "invocation"
      )
    ]

    index = Aspects.index(links, by_id)

    assert [["«transaction»", "framework", _], ["Filter.doFilter", "code", "before" <> _]] =
             Aspects.leaving(index, c.run.id, get.id)

    assert [["Filter.doFilter", "code", _]] = Aspects.leaving(index, c.helper.id, get.id)
    assert Aspects.leaving(index, c.run.id, c.operation.id) == []

    assert Aspects.index(Enum.reverse(links), by_id).leaving == index.leaving
  end

  test "a proxy frames calls on other objects only", c do
    tx = Aspect.intercepts(c.tx, c.run.id, phase: "around", mechanism: "proxy")
    index = Aspects.index([tx], c.by_id)

    assert {[["«transaction»", "framework", "around"]], :always} =
             Aspects.call(index, c.run.id, c.class.id, nil)

    assert Aspects.call(index, c.run.id, c.class.id, c.helper) == {[], :always}
    assert Aspects.running(index, c.run.id, c.class.id, nil) == [c.run.id, c.tx]

    # On another object, the class of the caller does not matter.
    on = fn object -> Aspects.index([tx], c.by_id, fn _from, _to -> object end) end
    assert {[_], :always} = Aspects.call(on.(:outside), c.run.id, c.class.id, c.helper)
    assert Aspects.call(on.(:inside), c.run.id, c.class.id, c.filter) == {[], :always}

    assert {[["«transaction» (possible)", "framework", "around"]], :always} =
             Aspects.call(on.(:mixed), c.run.id, c.class.id, c.filter)

    stop = put_in(tx.attributes["proceeds"], "never")
    index = Aspects.index([stop], c.by_id)
    assert {[_], :never} = Aspects.call(index, c.run.id, c.class.id, nil)
    assert Aspects.running(index, c.run.id, c.class.id, nil) == [c.tx]
    assert Aspects.running(index, c.run.id, c.class.id, c.helper) == nil
  end

  test "a method's own frame for the objects of some classes is possible", c do
    scope = %{"objects" => ["com.shop.A"]}
    tx = Aspect.intercepts(c.tx, c.run.id, phase: "around", mechanism: "proxy", scope: scope)
    detail = "around · on objects of A"

    index = Aspects.index([tx], c.by_id)
    assert Aspects.own(index, c.run.id) == [["«transaction» (possible)", "framework", detail]]

    held = &{:outside, %{{c.run.id, c.tx} => &1}}
    on = fn holds -> Aspects.index([tx], c.by_id, fn _from, _to -> held.(holds) end) end

    assert {[["«transaction»", "framework", ^detail]], :always} =
             Aspects.call(on.(:yes), c.run.id, c.class.id, c.filter)

    assert Aspects.call(on.(:no), c.run.id, c.class.id, c.filter) == {[], :always}
  end

  test "frames of an offered contract go round the activity, sorted by order", c do
    links = [
      c.exposes,
      Aspect.intercepts(c.tx, c.run.id, phase: "around", mechanism: "proxy"),
      Aspect.intercepts(c.filter.id, c.operation.id,
        side: "in",
        phase: "around",
        mechanism: "pipeline",
        binding: "global",
        order: 10
      )
    ]

    index = Aspects.index(links, c.by_id)

    assert Aspects.own(index, c.run.id) == [
             ["Filter.doFilter", "code", "around"],
             ["«transaction»", "framework", "around"]
           ]

    # The same frames, whatever the order of the links.
    assert Aspects.own(Aspects.index(Enum.reverse(links), c.by_id), c.run.id) ==
             Aspects.own(index, c.run.id)
  end

  test "frames go from the outside in by stage before order", c do
    interceptor = c.by_id[c.filter.parent]

    pre =
      Element.new("function", "app", "com.shop.Filter#preHandle()Z",
        name: "preHandle()",
        parent: interceptor.id
      )

    done =
      Element.new("function", "app", "com.shop.Filter#afterCompletion()V",
        name: "afterCompletion()",
        parent: interceptor.id
      )

    by_id = Map.merge(c.by_id, %{pre.id => pre, done.id => done})

    pipeline = fn from, phase, stage, order ->
      Aspect.intercepts(from, c.operation.id,
        side: "in",
        phase: phase,
        mechanism: "pipeline",
        binding: "global",
        stage: stage,
        order: order
      )
    end

    links = [
      c.exposes,
      Aspect.intercepts(c.tx, c.run.id, phase: "around", mechanism: "proxy", order: 0),
      pipeline.(pre.id, "before", "dispatch", 1),
      pipeline.(done.id, "after", "dispatch", 1),
      pipeline.(c.filter.id, "around", "transport", 100)
    ]

    expected = [
      ["Filter.doFilter", "code", "around"],
      ["Filter", "code", "preHandle before · afterCompletion after"],
      ["«transaction»", "framework", "around"]
    ]

    assert Aspects.own(Aspects.index(links, by_id), c.run.id) == expected
    assert Aspects.own(Aspects.index(Enum.reverse(links), by_id), c.run.id) == expected
  end

  # Service.run writes the table orders through the life of an Order
  # (persist), which Service.helper, a callback after persist, logs to the
  # table order_log; a bulk write has no callbacks.
  test "a call that accesses through the life of objects has a frame of its callbacks", c do
    order = Element.new("unit", "app", "com.shop.Order", name: "Order", parent: c.class.parent)
    orders = Element.new("dataset", "app", "sql app orders", name: "orders")
    log = Element.new("dataset", "app", "sql app order_log", name: "order_log")

    bulk =
      Element.new("function", "app", "com.shop.Service#bulk()V",
        name: "bulk()",
        parent: c.class.id
      )

    by_id = Map.merge(c.by_id, Map.new([order, orders, log, bulk], &{&1.id, &1}))
    lifecycle = [%{"entity" => "com.shop.Order", "events" => ["persist"]}]

    links = [
      Link.new("maps", order.id, orders.id),
      Link.new("writes", c.run.id, orders.id, %{"lifecycle" => lifecycle}),
      Link.new("writes", bulk.id, orders.id),
      Link.new("writes", c.helper.id, log.id),
      Aspect.intercepts(c.helper.id, order.id,
        phase: "after_returning",
        mechanism: "callback",
        binding: "annotation",
        event: "persist"
      )
    ]

    frame = ["Callbacks · Order", "callbacks", "persist", "", "Service.helper"]
    index = Aspects.index(links, by_id)
    assert Aspects.call(index, c.run.id, c.class.id, c.filter) == {[frame], :always}
    assert Aspects.call(index, bulk.id, c.class.id, c.filter) == {[], :always}
    assert Aspects.index(Enum.reverse(links), by_id) == index

    # What the callback writes is an effect of the call that runs it.
    effects = SdmapWebmap.Activity.effects(links, by_id, %{})
    names = effects.all |> Tuple.to_list() |> Enum.map(&elem(&1, 0))
    assert names == ["order_log", "orders"]
    assert effects.by_method[c.run.id] == {0b10, 0b11}
    assert effects.by_method[bulk.id] == {0b10, 0b10}
  end

  test "a call has the effects of what it runs: of what intercepts it, and of the method", c do
    [orders, log] =
      for t <- ~w(orders log), do: Element.new("dataset", "app", "sql app " <> t, name: t)

    by_id = Map.merge(c.by_id, Map.new([orders, log], &{&1.id, &1}))

    effects = fn proceeds ->
      links = [
        Link.new("calls", c.filter.id, c.run.id),
        Link.new("calls", c.helper.id, c.run.id),
        Link.new("writes", c.run.id, orders.id),
        Link.new("writes", c.operation.id, log.id),
        Aspect.intercepts(
          c.operation.id,
          c.run.id,
          [phase: "around", mechanism: "proxy", binding: "annotation"] ++ proceeds
        )
      ]

      index = Aspects.index(links, by_id)
      class = &by_id[&1].parent

      intercepted = &Aspects.running(index, &2, class.(&2), by_id[&1])

      SdmapWebmap.Activity.effects(links, by_id, %{}, %{}, intercepted)
    end

    # log is effect 0, orders effect 1.
    found = effects.([])
    assert found.by_method[c.run.id] == {0b10, 0b10}
    assert found.by_method[{c.run.id, [c.run.id, c.operation.id]}] == {0b10, 0b11}
    assert found.by_method[c.filter.id] == {0, 0b11}
    # A call within the class does not pass the proxy.
    assert found.by_method[c.helper.id] == {0, 0b10}

    assert effects.(proceeds: "never").by_method[c.filter.id] == {0, 0b01}
  end

  # `filter` runs round `run`: it writes to log on lines 3 and 9, reads
  # flags on line 3 and calls `helper`, which writes orders, on line 9; it
  # goes on on line 5. The class of a method `caller` calls `run`.
  defp round_run(c, filter_attributes, link, opts \\ []) do
    [orders, log, flags] =
      for t <- ~w(orders log flags), do: Element.new("dataset", "app", "sql app " <> t, name: t)

    call = &%{"kind" => "call", "method" => &1, "line" => &2}

    flow = fn calls ->
      nodes = [%{"kind" => "initial"}] ++ calls ++ [%{"kind" => "final"}]
      edges = for i <- 0..length(calls), do: %{"from" => i, "to" => i + 1}
      %{"control_flow" => %{"nodes" => nodes, "edges" => edges}}
    end

    calls = [call.("x.Db#a()V", 3), call.("x.Point#go()V", 5), call.(c.helper.key, 9)]
    filter = %{c.filter | attributes: Map.merge(flow.(calls), filter_attributes)}
    caller_class = Element.new("unit", "app", "com.shop.Caller", name: "Caller")

    caller =
      Element.new("function", "app", "com.shop.Caller#go()V",
        name: "go()",
        parent: caller_class.id,
        attributes:
          flow.([
            Map.merge(
              call.(c.run.key, 7),
              if(opts[:dispatch], do: %{"dispatch" => true}, else: %{})
            )
          ])
      )

    added = [orders, log, flags, filter, caller_class, caller]
    by_id = Map.merge(c.by_id, Map.new(added, &{&1.id, &1}))

    links = [
      Link.new("calls", caller.id, c.run.id),
      Link.new("writes", c.run.id, orders.id),
      Link.new("writes", filter.id, log.id, %{"lines" => [3, 9]}),
      Link.new("reads", filter.id, flags.id, %{"lines" => [3]}),
      Link.new("calls", filter.id, c.helper.id),
      Link.new("writes", c.helper.id, orders.id),
      Aspect.intercepts(filter.id, c.run.id, [mechanism: "proxy", binding: "pattern"] ++ link)
    ]

    elements = Map.values(by_id)
    targets = SdmapReach.CallTargets.find(elements, links)
    index = Aspects.index(links, by_id, SdmapReach.CallTargets.object(targets, by_id))
    class = &by_id[&1].parent

    intercepted = &Aspects.running(index, &2, class.(&2), by_id[&1])

    proceeds = SdmapUml.Sequence.proceeds(Map.values(by_id), links)
    numbers = by_id |> Map.keys() |> Enum.sort() |> Enum.with_index() |> Map.new()

    env = %{
      by_key: Map.new(Map.values(by_id), &{&1.key, &1}),
      by_id: by_id,
      numbers: numbers,
      ids: Map.new(numbers, fn {id, n} -> {n, id} end),
      beans: %{numbers[c.class.id] => numbers[c.class.id]},
      behaviours: MapSet.new(),
      roots: MapSet.new(),
      calls: %{},
      links: %{},
      files: %{filter.id => "f1"},
      aspects: index,
      dispatch: if(opts[:dispatch], do: SdmapReach.CallTargets.index(targets, elements)),
      effects: SdmapWebmap.Activity.effects(links, by_id, %{}, %{}, intercepted, proceeds)
    }

    activity = SdmapWebmap.Activity.build(caller, env, nil)
    names = fn [_, effects | _] -> for [name | _] <- effects, do: name end

    steps =
      for ["action", _line, label, target, _, _, [file | _] = extra] <- activity["nodes"],
          do: {label, env.by_id[env.ids[target]].name, file, names.(extra)}

    {steps, activity}
  end

  @goes_on %{"steps" => [%{"layer" => "spring", "kind" => "proceed", "nodes" => [2]}]}

  test "what code does round a call stands before and after it in the frame", c do
    {steps, activity} = round_run(c, @goes_on, phase: "around")

    assert steps == [
             {"Service.run()", "run()", nil, ["orders"]},
             {"before proceed()", "doFilter()", "f1", ["flags", "log"]},
             {"after proceed()", "doFilter()", "f1", ["log", "orders"]}
           ]

    # The frame names its steps; the flow goes through the call alone.
    assert %{"nodes" => [[1, [["Filter.doFilter", "code", "around", [3], [4]]]]]} =
             activity["aspects"]

    assert activity["edges"] == [[0, 1, nil], [1, 2, nil]]
  end

  test "the branch for a class of object has the frames that hold for that class", c do
    service = fn e -> put_in(e.attributes["access"], ["public"]) end
    subs = for n <- ~w(A B), do: heir("com.shop." <> n, c.class)
    c = %{c | by_id: Map.merge(c.by_id, Map.new([service.(c.run) | subs], &{&1.id, &1}))}
    link = [phase: "before", scope: %{"objects" => ["com.shop.A"]}]

    {_steps, activity} = round_run(c, %{}, link, dispatch: true)
    branches = for [from, to, name] <- activity["edges"], name in ~w(A B), do: {name, from, to}
    assert [{"A", _, a}, {"B", _, b}] = Enum.sort(branches)

    # The step of the advice is in the branch for A alone, and what the
    # other one shows is what the method does itself.
    assert %{"nodes" => [[^a, [["Filter.doFilter", "code", detail, [step], []]]]]} =
             activity["aspects"]

    assert detail == "before · on objects of A"

    effects = fn i ->
      for [n | _] <- activity["nodes"] |> Enum.at(i) |> Enum.at(6) |> Enum.at(1), do: n
    end

    assert {effects.(a), effects.(b)} == {["orders"], ["orders"]}
    assert effects.(step) == ["flags", "log", "orders"]
  end

  defp heir(key, class) do
    attributes = %{"kind" => "class", "access" => ["public"], "super" => class.key}

    Element.new("unit", "app", key,
      name: key |> String.split(".") |> List.last(),
      attributes: attributes
    )
  end

  test "advice before or after a call has one step, and code without effects none", c do
    all = ["flags", "log", "orders"]
    labels = fn {steps, _} -> for {label, _, _, effects} <- steps, do: {label, effects} end
    call = {"Service.run()", ["orders"]}

    assert labels.(round_run(c, %{}, phase: "before")) == [call, {"before proceed()", all}]
    assert labels.(round_run(c, %{}, phase: "after")) == [call, {"after proceed()", all}]

    # Where code never goes on, the method does not run.
    assert labels.(round_run(c, %{}, phase: "around", proceeds: "never")) ==
             [{"Service.run() (never runs)", []}, {"before proceed()", all}]
  end

  test "where code goes on, it and what it calls to do so lead to the methods", c do
    advice = fn element, key ->
      nodes = [%{"kind" => "initial"}, %{"kind" => "call", "method" => key}]
      step = %{"layer" => "spring", "kind" => "proceed", "nodes" => [1]}
      %{element | attributes: %{"control_flow" => %{"nodes" => nodes}, "steps" => [step]}}
    end

    filter = advice.(c.filter, c.helper.key)
    helper = advice.(c.helper, "x.Point#proceed()V")
    by_id = Map.merge(c.by_id, %{filter.id => filter, helper.id => helper})
    link = Aspect.intercepts(filter.id, c.run.id, phase: "around", mechanism: "proxy")

    assert Aspects.index([link], by_id).intercepted ==
             %{filter.id => {[c.run.id], 1}, helper.id => {[c.run.id], 1}}
  end

  # Envers runs after an Order or a Customer is persisted: a write of an
  # Order reaches the audit table of orders and REVINFO, not that of
  # customers.
  test "a callback's access for some entities alone is an effect where it runs for them", c do
    parent = c.class.parent
    order = Element.new("unit", "app", "com.shop.Order", name: "Order", parent: parent)
    customer = Element.new("unit", "app", "com.shop.Customer", name: "Customer", parent: parent)

    [orders, orders_aud, customer_aud, revinfo] =
      for t <- ~w(orders orders_aud customer_aud revinfo),
          do: Element.new("dataset", "app", "sql app " <> t, name: t)

    envers = Element.new("component", "app", "aspect hibernate_envers audit", name: "Envers")

    by_id =
      Map.merge(
        c.by_id,
        Map.new(
          [order, customer, orders, orders_aud, customer_aud, revinfo, envers],
          &{&1.id, &1}
        )
      )

    audit = fn entity ->
      Aspect.intercepts(envers.id, entity.id,
        phase: "after_returning",
        mechanism: "callback",
        binding: "annotation",
        event: "persist"
      )
    end

    lifecycle = [%{"entity" => "com.shop.Order", "events" => ["persist"]}]

    links = [
      Link.new("maps", order.id, orders.id),
      Link.new("writes", c.run.id, orders.id, %{"lifecycle" => lifecycle}),
      audit.(order),
      audit.(customer),
      Link.new("writes", envers.id, orders_aud.id, %{"entities" => ["com.shop.Order"]}),
      Link.new("writes", envers.id, customer_aud.id, %{"entities" => ["com.shop.Customer"]}),
      Link.new("writes", envers.id, revinfo.id)
    ]

    effects = SdmapWebmap.Activity.effects(links, by_id, %{})
    names = effects.all |> Tuple.to_list() |> Enum.map(&elem(&1, 0))
    assert names == ["orders", "orders_aud", "revinfo"]
    # Its own write and the audit of orders, then REVINFO through Envers.
    assert effects.by_method[c.run.id] == {0b011, 0b111}
  end
end
