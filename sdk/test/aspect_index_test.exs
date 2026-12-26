# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: Apache-2.0

defmodule SdmapSdk.Aspect.IndexTest do
  use ExUnit.Case, async: true

  alias SdmapSdk.{Aspect, Element, Link}
  alias SdmapSdk.Aspect.Index

  # An artifact with a package org.shop.service: the beans OrderService
  # and PaymentService (each represented by a Spring component) and the
  # helper MoneyUtil; a sub-package with one more bean; an advice method
  # in an aspect class elsewhere; an operation that OrderService exposes.
  defp fixture do
    artifact = Element.new("artifact", "s", "app")
    pkg = Element.new("namespace", "s", "org.shop.service", parent: artifact.id)
    sub = Element.new("namespace", "s", "org.shop.service.internal", parent: pkg.id)
    aop = Element.new("namespace", "s", "org.shop.aop", parent: artifact.id)

    class = fn package, name -> Element.new("unit", "s", name, parent: package.id) end
    method = fn c, name -> Element.new("function", "s", c.key <> "#" <> name, parent: c.id) end

    order = class.(pkg, "org.shop.service.OrderService")
    payment = class.(pkg, "org.shop.service.PaymentService")
    money = class.(pkg, "org.shop.service.MoneyUtil")
    audit = class.(sub, "org.shop.service.internal.AuditService")
    aspect = class.(aop, "org.shop.aop.LogAspect")

    methods = %{
      place: method.(order, "place()V"),
      pay: method.(payment, "pay()V"),
      round: method.(money, "round()V"),
      audit: method.(audit, "audit()V"),
      time: method.(aspect, "time()V")
    }

    beans =
      for c <- [order, payment, audit],
          do: Element.new("component", "s", c.key, attributes: %{"framework" => "spring"})

    other = Element.new("component", "s", money.key, attributes: %{"framework" => "other"})
    operation = Element.new("operation", "s", "POST /orders")

    elements =
      [artifact, pkg, sub, aop, order, payment, money, audit, aspect, operation, other] ++
        beans ++ Map.values(methods)

    represents =
      for {b, c} <- Enum.zip(beans ++ [other], [order, payment, audit, money]),
          do: Link.new("represents", b.id, c.id)

    %{
      by_id: Map.new(elements, &{&1.id, &1}),
      represents: represents,
      pkg: pkg,
      order: order,
      operation: operation,
      aspect_class: aspect.id,
      m: methods
    }
  end

  @spring %{"represented_by" => %{"framework" => "spring"}}

  defp link(f, to, opts \\ []),
    do: Aspect.intercepts(f.m.time.id, to, [phase: "around", mechanism: "proxy"] ++ opts)

  test "a link to a package without scope stands for every method below it" do
    f = fixture()
    l = link(f, f.pkg.id, binding: "pattern")
    index = Index.new(f.by_id, [l | f.represents])

    assert Index.places(index, l) ==
             Enum.sort(for k <- [:place, :pay, :round, :audit], do: f.m[k].id)
  end

  test "a scope narrows a package link to the classes that matching components represent" do
    f = fixture()
    l = link(f, f.pkg.id, binding: "pattern", scope: @spring)
    assert l.attributes["scope"] == @spring
    index = Index.new(f.by_id, [l | f.represents])

    # Forward: the beans, the one in the sub-package too; not MoneyUtil.
    assert Index.places(index, l) == Enum.sort(for k <- [:place, :pay, :audit], do: f.m[k].id)

    # Backward: the same answer from each method.
    assert Index.interceptors(index, f.m.place.id) == [l]
    assert Index.interceptors(index, f.m.audit.id) == [l]
    assert Index.interceptors(index, f.m.round.id) == []
    assert Index.interceptors(index, f.m.time.id) == []
  end

  test "every attribute of represented_by must match" do
    f = fixture()
    scope = %{"represented_by" => %{"framework" => "spring", "kind" => "service"}}
    l = link(f, f.pkg.id, scope: scope)
    index = Index.new(f.by_id, [l | f.represents])
    assert Index.places(index, l) == []
  end

  # A bean class with methods of every kind, added to the fixture's package.
  defp stock(f) do
    stock = Element.new("unit", "s", "org.shop.service.StockService", parent: f.pkg.id)

    method = fn name, access ->
      attributes = if access, do: %{"access" => access}, else: %{}

      Element.new("function", "s", stock.key <> "#" <> name,
        parent: stock.id,
        attributes: attributes
      )
    end

    m = %{
      init: method.("<init>()V", ["public"]),
      clinit: method.("<clinit>()V", ["static"]),
      take: method.("take()V", ["public"]),
      check: method.("check()V", ["protected"]),
      helper: method.("helper()V", ["private"]),
      locked: method.("locked()V", ["final", "public"]),
      inherited: method.("hashCode()I", nil)
    }

    bean = Element.new("component", "s", stock.key, attributes: %{"framework" => "spring"})
    by_id = Map.merge(f.by_id, Map.new([stock, bean | Map.values(m)], &{&1.id, &1}))

    %{f | by_id: by_id, represents: [Link.new("represents", bean.id, stock.id) | f.represents]}
    |> Map.merge(%{stock: stock, s: m})
  end

  @proxied %{"access_none" => ["abstract", "final", "private", "static"], "initializers" => false}

  test "scope.methods narrows a class link to the methods its rules keep, both ways" do
    f = stock(fixture())
    l = link(f, f.stock.id, binding: "annotation", scope: %{"methods" => @proxied})
    index = Index.new(f.by_id, [l | f.represents])

    assert Index.places(index, l) ==
             Enum.sort(for k <- [:take, :check, :inherited], do: f.s[k].id)

    for k <- [:init, :clinit, :helper, :locked],
        do: assert(Index.interceptors(index, f.s[k].id) == [])

    assert Index.interceptors(index, f.s.take.id) == [l]

    public = %{"access_any" => ["public"], "initializers" => false}
    only_public = link(f, f.stock.id, scope: %{"methods" => public})

    assert Index.places(Index.new(f.by_id, [only_public]), only_public) ==
             [f.s.locked.id, f.s.take.id] |> Enum.sort()
  end

  test "scope.methods and represented_by together narrow a package link" do
    f = stock(fixture())
    scope = Map.put(@spring, "methods", @proxied)
    l = link(f, f.pkg.id, binding: "pattern", scope: scope)
    index = Index.new(f.by_id, [l | f.represents])

    expected = [f.m.place, f.m.pay, f.m.audit, f.s.take, f.s.check, f.s.inherited]
    assert Index.places(index, l) == expected |> Enum.map(& &1.id) |> Enum.sort()
    assert Index.interceptors(index, f.m.round.id) == []
    assert Index.interceptors(index, f.s.helper.id) == []
  end

  test "a link for the objects of some classes stands for its method, both ways" do
    f = fixture()
    l = link(f, f.m.place.id, scope: %{"objects" => [f.order.key]})
    index = Index.new(f.by_id, [l | f.represents])
    assert Index.places(index, l) == [f.m.place.id]
    assert Index.interceptors(index, f.m.place.id) == [l]

    access = %{
      element: &f.by_id[&1],
      intercepts_to: &if(&1 == l.to, do: [l], else: []),
      represented_by: fn _ -> [] end
    }

    assert Index.resolve(access, f.m.place.id) == [l]
  end

  test "an empty scope stands for nothing" do
    f = fixture()
    l = link(f, f.pkg.id, scope: %{})
    assert Index.places(Index.new(f.by_id, [l | f.represents]), l) == []
  end

  test "links to methods, classes and contracts; backward links sorted" do
    f = fixture()
    to_class = link(f, f.order.id, binding: "annotation")
    to_method = Aspect.intercepts(f.m.pay.id, f.m.place.id, phase: "before")

    to_contract =
      Aspect.intercepts(f.m.time.id, f.operation.id, phase: "before", side: "in")

    links = [to_contract, to_method, to_class | f.represents]
    index = Index.new(f.by_id, links)

    assert Index.places(index, to_class) == [f.m.place.id]
    assert Index.places(index, to_contract) == [f.operation.id]
    assert Index.interceptors(index, f.operation.id) == [to_contract]

    assert Index.interceptors(index, f.m.place.id) ==
             Enum.sort_by([to_class, to_method], &Link.sort_key/1)
  end

  # An access over the elements and links in memory, as a reader on disk
  # would give it.
  defp access(by_id, links) do
    %{
      element: &by_id[&1],
      intercepts_to: fn id -> for %Link{type: "intercepts", to: ^id} = l <- links, do: l end,
      represented_by: fn id -> for %Link{type: "represents", to: ^id, from: f} <- links, do: f end
    }
  end

  test "resolve/2 through an access answers as interceptors/2 does" do
    f = stock(fixture())
    proxied = %{"methods" => @proxied}

    links =
      [
        link(f, f.pkg.id, binding: "pattern", scope: Map.put(@spring, "methods", @proxied)),
        link(f, f.stock.id, scope: proxied),
        link(f, f.order.id),
        Aspect.intercepts(f.m.pay.id, f.m.place.id, phase: "before"),
        Aspect.intercepts(f.m.time.id, f.operation.id, phase: "before", side: "in")
      ] ++ f.represents

    index = Index.new(f.by_id, links)
    access = access(f.by_id, links)

    for id <- Map.keys(f.by_id) do
      assert Index.resolve(access, id) == Index.interceptors(index, id), id
    end

    assert Index.resolve(access, "missing") == []
  end

  test "a callback to a class stands for its objects, not its methods, both ways" do
    f = fixture()

    callback =
      Aspect.intercepts(f.m.time.id, f.order.id,
        phase: "before",
        mechanism: "callback",
        event: ~w(persist update)
      )

    links = [callback, link(f, f.order.id)] ++ f.represents
    index = Index.new(f.by_id, links)
    access = access(f.by_id, links)

    assert Index.places(index, callback) == [f.order.id]
    assert Index.interceptors(index, f.order.id) == [callback]
    assert Index.resolve(access, f.order.id) == [callback]
    assert Index.interceptors(index, f.m.place.id) == [link(f, f.order.id)]
    assert Index.resolve(access, f.m.place.id) == [link(f, f.order.id)]
  end

  test "lifecycle/2 gives the callbacks of the entities an access names, by event and phase" do
    f = fixture()
    table = Element.new("dataset", "s", "sql orders")
    other = Element.new("unit", "s", "org.shop.service.Other", parent: f.pkg.id)
    by_id = f.by_id |> Map.put(table.id, table) |> Map.put(other.id, other)

    callback = fn method, phase, events, order ->
      Aspect.intercepts(method.id, f.order.id,
        phase: phase,
        mechanism: "callback",
        event: events,
        order: order
      )
    end

    stamp = callback.(f.m.time, "before", ~w(persist update), 1)
    created = callback.(f.m.pay, "after_returning", "persist", 0)
    loaded = callback.(f.m.round, "after_returning", "load", 2)

    links =
      [stamp, created, loaded, Link.new("maps", f.order.id, table.id)] ++
        [Link.new("maps", other.id, table.id)] ++ f.represents

    access =
      Map.put(access(by_id, links), :mapped_by, fn id ->
        for %Link{type: "maps", to: ^id, from: from} <- links, do: from
      end)

    write = fn entries ->
      Link.new("writes", f.m.place.id, table.id, %{"lifecycle" => entries})
    end

    order = f.order.key

    assert Index.lifecycle(access, write.([%{"entity" => order, "events" => ["persist"]}])) ==
             {[stamp], [created]}

    assert Index.lifecycle(access, write.([%{"entity" => order, "events" => ["load"]}])) ==
             {[], [loaded]}

    # Another entity of the same table, or no lifecycle, runs nothing.
    assert Index.lifecycle(access, write.([%{"entity" => other.key, "events" => ["persist"]}])) ==
             {[], []}

    assert Index.lifecycle(access, Link.new("writes", f.m.place.id, table.id)) == {[], []}
  end

  test "interceptors run from the outside in: by stage, then order, then code" do
    f = fixture()
    to = f.m.place.id

    filter =
      Aspect.intercepts(f.m.time.id, to,
        phase: "around",
        mechanism: "pipeline",
        stage: "transport"
      )

    handler =
      Aspect.intercepts(f.m.pay.id, to,
        phase: "after_throwing",
        mechanism: "pipeline",
        stage: "handling"
      )

    pipeline = Aspect.intercepts(f.m.round.id, to, phase: "before", mechanism: "pipeline")
    late = Aspect.intercepts(f.m.audit.id, to, phase: "around", mechanism: "proxy")

    early =
      Aspect.intercepts(f.m.time.id <> "x", to, phase: "around", mechanism: "proxy", order: 5)

    assert Index.stage(pipeline) == "dispatch"
    assert Index.stage(late) == "invocation"

    assert Index.outside_in([late, handler, early, pipeline, filter]) == [
             filter,
             pipeline,
             early,
             late,
             handler
           ]
  end

  test "a call within one class does not pass a proxy" do
    f = fixture()
    proxy = link(f, f.m.place.id)

    pipeline =
      Aspect.intercepts(f.m.time.id, f.m.place.id, phase: "before", mechanism: "pipeline")

    refute Index.passes?(proxy, f.order.id, f.order.id)
    assert Index.passes?(proxy, nil, f.order.id)
    assert Index.passes?(proxy, f.aspect_class, f.order.id)
    assert Index.passes?(pipeline, f.order.id, f.order.id)
  end

  describe "runs/1" do
    defp ran(links) do
      {runs, place} = links |> Enum.map(&advice/1) |> Index.runs()
      {Map.new(runs, fn {l, runs} -> {l.from, runs} end), place}
    end

    defp advice({from, opts}), do: Aspect.intercepts(from, "place", [phase: "around"] ++ opts)

    test "all run where all proceed, code for a failure only may" do
      assert ran([]) == {%{}, :always}
      assert ran([{"a", order: 1}, {"b", []}]) == {%{"a" => :always, "b" => :always}, :always}
      assert ran([{"a", heuristic: true}]) == {%{"a" => :possible}, :always}

      failing = Aspect.intercepts("a", "place", phase: "after_throwing")
      assert {[{^failing, :possible}], :always} = Index.runs([failing])
    end

    test "nothing runs behind code that never proceeds" do
      links = [{"a", order: 1}, {"b", order: 2, proceeds: "never"}, {"c", order: 3}]
      assert ran(links) == {%{"a" => :always, "b" => :always, "c" => :never}, :never}
    end

    test "what is behind code that may proceed, or may run itself, is possible" do
      possible = {%{"a" => :always, "b" => :possible}, :possible}
      assert ran([{"a", order: 1, proceeds: "possible"}, {"b", order: 2}]) == possible

      assert ran([{"a", order: 1, proceeds: "never", heuristic: true}, {"b", order: 2}]) ==
               {%{"a" => :possible, "b" => :possible}, :possible}
    end

    test "of two at the same place in the order, either may be outside" do
      assert ran([{"a", proceeds: "never"}, {"b", []}]) ==
               {%{"a" => :always, "b" => :possible}, :never}

      assert ran([{"a", []}, {"b", proceeds: "never"}]) ==
               {%{"a" => :possible, "b" => :always}, :never}
    end

    test "code after a return may not run where code inside throws" do
      after_return = Aspect.intercepts("a", "place", phase: "after_returning", order: 1)
      throws = Aspect.intercepts("b", "place", phase: "before", order: 2, proceeds: "never")

      assert {[{^after_return, :possible}, {^throws, :always}], :never} =
               Index.runs([throws, after_return])
    end
  end

  test "the order of the links does not change the result" do
    f = fixture()
    links = [link(f, f.pkg.id, scope: @spring), link(f, f.order.id) | f.represents]
    expected = Index.new(f.by_id, links)
    ids = Map.keys(f.by_id)

    # Every rotation of the links, and each reversed.
    orders =
      for i <- 0..(length(links) - 1),
          rotated = Enum.drop(links, i) ++ Enum.take(links, i),
          order <- [rotated, Enum.reverse(rotated)],
          do: order

    for order <- orders do
      index = Index.new(f.by_id, order)

      for id <- ids do
        assert Index.interceptors(index, id) == Index.interceptors(expected, id)
      end
    end
  end
end
