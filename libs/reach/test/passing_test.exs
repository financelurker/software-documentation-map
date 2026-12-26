# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapReach.PassingTest do
  use ExUnit.Case, async: true

  alias SdmapReach.{CallTargets, Passing}
  alias SdmapSdk.{Aspect, Element, Link}

  @this %{"this" => true}

  # Service has save(), and a field `self` that holds an injected Service,
  # `made` that holds one of its own, and `any` that nothing in sight
  # fills. Sub, below it, overrides save(). Other has a field `service`
  # with an injected Service; Inner has `outer`, which gets the object that
  # creates it.
  defp map(callers) do
    [service, other, inner] = for n <- ~w(Service Other Inner), do: class("x." <> n)
    sub = class("x.Sub", %{"super" => "x.Service"})
    save = method(service, "save")
    own = method(sub, "save")

    fill = fn class, name, value, nodes ->
      write = %{"kind" => "write", "class" => class.key, "field" => name, "value" => value}
      a = Map.put(flow(nodes ++ [write]), "kind", "constructor")
      method(class, "<init>", a, "(Lx/Service;)V")
    end

    init = fill.(service, "made", %{"node" => 1}, [create("x.Service")])
    outer = fill.(inner, "outer", %{"parameter" => 0}, [])

    fields =
      &%{
        "fields" => for(n <- &1, do: %{"name" => n, "access" => ["private"], "annotations" => []})
      }

    at = &put_in(&1.attributes, Map.merge(&1.attributes, fields.(&2)))
    service = at.(service, ~w(self made any))
    inner = at.(inner, ~w(outer))

    methods =
      for {class, name, nodes, more} <- callers,
          do: method(class(class), name, Map.merge(flow(nodes), more))

    injects = fn from, field ->
      point = %{"field" => field, "beans" => ["x.Service"]}
      Link.new("injects", from.id, service.id, %{"points" => [point]})
    end

    links = [
      Link.new("overrides", own.id, save.id),
      injects.(service, "self"),
      injects.(other, "service")
    ]

    # Only a call that its links show is seen to hand something over.
    calls =
      for m <- methods,
          key <-
            Enum.uniq(for %{"method" => key} <- m.attributes["control_flow"]["nodes"], do: key),
          to <- [save, outer],
          to.key == key,
          do: Link.new("calls", m.id, to.id)

    {[service, sub, other, inner, save, own, init, outer | methods], links ++ calls}
  end

  # What is found for the call of Service.save() by the one method with
  # these nodes.
  defp found(class, nodes, more \\ %{}, others \\ []) do
    {elements, links} = map([{class, "go", nodes, more} | others])
    at = Map.new(elements, &{&1.key, &1.id})
    passing = elements |> CallTargets.find(links) |> CallTargets.passing()
    passing[{at[class <> "#go()V"], at["x.Service#save()V"]}]
  end

  defp save(on), do: %{"kind" => "call", "method" => "x.Service#save()V", "on" => on}
  defp create(class), do: %{"kind" => "create", "class" => class}
  defp held(field), do: %{"field" => field, "of" => @this}

  test "a call on this or on an object that the code makes is inside" do
    # The classes say so already, unless a subclass may run its own.
    assert found("x.Sub", [save(@this)]) == :inside
    assert found("x.Other", [create("x.Service"), save(%{"node" => 1})]) == :inside
    assert found("x.Other", [save(held("made"))]) == nil
  end

  test "a call on an injected object is outside, also in the same class" do
    assert found("x.Service", [save(held("self"))]) == :outside

    provided = %{"kind" => "call", "method" => "lib.Provider#get()V", "on" => held("self")}
    assert found("x.Service", [provided, save(%{"node" => 1})]) == :outside

    # From another class, that is what the classes say.
    assert found("x.Other", [save(held("service"))]) == nil
  end

  test "what the code does not place is unclear in the class itself" do
    assert found("x.Service", [save(held("any"))]) == :unclear
    assert found("x.Service", [save(%{"parameter" => 0})]) == :unclear
    assert found("x.Other", [save(%{"parameter" => 0})]) == nil
  end

  test "calls on several objects are mixed" do
    nodes = [save(@this), save(held("self"))]
    assert found("x.Service", nodes) == :mixed

    either = %{"one_of" => [@this, held("self")]}
    assert found("x.Service", [save(either)]) == :mixed
  end

  test "a field and a parameter hold what the code hands them" do
    assert found("x.Service", [save(held("made"))]) == :inside

    inner = %{
      "kind" => "create",
      "class" => "x.Inner",
      "method" => "x.Inner#<init>(Lx/Service;)V"
    }

    maker = {"x.Service", "make", [Map.put(inner, "from", [@this])], %{}}
    assert found("x.Inner", [save(held("outer"))], %{}, [maker]) == :inside

    # Without what makes it, the classes decide.
    assert found("x.Inner", [save(held("outer"))]) == nil
  end

  test "a truncated flow leaves it to the classes" do
    cut = %{"control_flow" => %{"nodes" => [%{"kind" => "initial"}, save(@this)]}}
    assert found("x.Sub", [], cut) == :inside
    assert found("x.Sub", [], put_in(cut["control_flow"]["truncated"], true)) == nil
  end

  test "the object also holds for the method that runs for the one called" do
    {elements, links} = map([{"x.Service", "go", [save(held("self"))], %{}}])
    at = Map.new(elements, &{&1.key, &1.id})
    targets = CallTargets.find(elements, links)
    object = CallTargets.object(targets, Map.new(elements, &{&1.id, &1}))

    assert object.(at["x.Service#go()V"], at["x.Service#save()V"]) == :outside
    assert object.(at["x.Service#go()V"], at["x.Sub#save()V"]) == :outside
    assert object.(at["x.Sub#save()V"], at["x.Service#save()V"]) == nil

    for _ <- 1..5 do
      other = CallTargets.find(Enum.shuffle(elements), Enum.shuffle(links))
      assert CallTargets.passing(other) == CallTargets.passing(targets)
    end
  end

  test "only the code of a proxy depends on the object" do
    [proxy, woven] =
      for m <- ~w(proxy weaving), do: Aspect.intercepts("a", "b", phase: "around", mechanism: m)

    passes = &Passing.passes(proxy, &1, &2, "c")

    assert for(o <- [nil, :inside, :outside, :mixed, :unclear], do: passes.(o, "c")) ==
             [:no, :no, :yes, :maybe, :maybe]

    assert for(o <- [nil, :inside, :outside, :mixed, :unclear], do: passes.(o, "d")) ==
             [:yes, :no, :yes, :maybe, :yes]

    assert Passing.through([proxy, woven], :inside, "d", "c") == [woven]

    assert [%Link{attributes: %{"heuristic" => true}}, ^woven] =
             Passing.through([proxy, woven], :mixed, "c", "c")
  end

  defp flow(nodes), do: %{"control_flow" => %{"nodes" => [%{"kind" => "initial"} | nodes]}}

  defp class(key, attributes \\ %{}),
    do: Element.new("unit", "s", key, name: key, attributes: attributes)

  defp method(class, name, attributes \\ %{}, signature \\ "()V") do
    Element.new("function", "s", "#{class.key}##{name}#{signature}",
      name: "#{name}()",
      parent: class.id,
      attributes: attributes
    )
  end

  describe "a link for the objects of some classes" do
    # Base.run() is inherited by the beans A and B and by C, which is
    # none. User has a field for each, one for Base with A or B, and one
    # that nothing in sight fills. The audit runs for objects of A.
    defp objects(nodes) do
      base = class("x.Base")
      run = method(base, "run")
      subs = for n <- ~w(A B C), do: class("x." <> n, %{"super" => "x.Base"})
      user = class("x.User")
      go = method(user, "go", flow(nodes))
      audit = method(class("x.Audit"), "audit")

      points = [
        %{"field" => "a", "beans" => ["x.A"]},
        %{"field" => "b", "beans" => ["x.B"]},
        %{"field" => "both", "beans" => ["x.A", "x.B"]}
      ]

      link =
        Aspect.intercepts(audit.id, run.id,
          phase: "before",
          mechanism: "proxy",
          scope: %{"objects" => ["x.A"]}
        )

      links = [
        Link.new("injects", user.id, base.id, %{"points" => points}),
        Link.new("calls", go.id, run.id, %{"dispatch" => true}),
        link
      ]

      {[base, run, user, go, audit | subs], links, link, go, run}
    end

    defp run(on),
      do: %{"kind" => "call", "method" => "x.Base#run()V", "dispatch" => true, "on" => on}

    defp passes(nodes) do
      {elements, links, link, go, run} = objects(nodes)
      targets = CallTargets.find(elements, links)
      assert CallTargets.find(Enum.reverse(elements), Enum.reverse(links)) == targets
      at = CallTargets.object(targets, Map.new(elements, &{&1.id, &1})).(go.id, run.id)
      Passing.passes(link, at, go.parent, run.parent)
    end

    test "holds for a call if the object is of one of them" do
      assert passes([run(held("a"))]) == :yes
      assert passes([run(held("b"))]) == :no
      assert passes([run(held("both"))]) == :maybe
      assert passes([run(held("a")), run(held("b"))]) == :maybe
      assert passes([run(%{"parameter" => 0})]) == :maybe
      # Not where the call does not pass the proxy at all.
      assert passes([create("x.A"), run(%{"node" => 1})]) == :no
    end

    test "may hold where the map does not tell the object" do
      direct = Map.delete(run(held("a")), "dispatch")
      assert passes([direct]) == :maybe
      assert passes([]) == :maybe
    end

    test "holds for a contract by the beans it enters the method on" do
      {_, _, link, _, run} = objects([])
      entered = &Passing.passes(link, Passing.entered(&1), nil, run.parent)
      assert entered.(["x.A"]) == :yes
      assert entered.(["x.B"]) == :no
      assert entered.(["x.A", "x.B"]) == :maybe
      assert entered.(nil) == :maybe
      assert [%{attributes: %{"heuristic" => true}}] = Passing.through([link], nil, nil, nil)
    end
  end
end
