# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapReach.EntriesTest do
  use ExUnit.Case, async: true

  alias SdmapReach.{CallTargets, Entries}
  alias SdmapSdk.{Element, Link}

  @run "x.Port#run()V"
  @a "x.A#run()V"
  @b "x.B#run()V"
  @this %{"this" => true}
  @field %{"field" => "port", "of" => @this}
  @first %{"parameter" => 0}

  # The classes A and B implement Port.run(). `code` gives the methods of
  # the app: each key with its nodes and, if any, other attributes; the
  # links follow from the nodes. The app has an entry for `App.a()` and one
  # for `App.b()`. Gives, for both, the keys of the methods that `caller`
  # calls for it, or nil where the entry says nothing.
  defp calls(caller, code, options \\ []) do
    units = units(options[:field] || %{})
    bodies = Map.merge(%{@run => nil, @a => [], @b => []}, code)
    methods = for {key, body} <- bodies, into: %{}, do: {key, method(key, body, units)}
    contract = Element.new("operation", "s", "http GET /", name: "GET /")
    elements = Map.values(units) ++ Map.values(methods) ++ [contract]
    keys = Map.new(elements, &{&1.id, &1.key})

    entries =
      for name <- ["a", "b"], do: Link.new("exposes", methods["x.App##{name}()V"].id, contract.id)

    links =
      Enum.shuffle(entries ++ overrides(methods) ++ Enum.flat_map(methods, &out(&1, methods)))

    found = Entries.calls(elements, links, CallTargets.find(elements, links))
    assert Enum.map(found, &{&1.from, &1.to}) == Enum.map(links, &{&1.from, &1.to})

    for name <- ["a", "b"] do
      entry = Enum.find(found, &(&1.type == "exposes" and keys[&1.from] == "x.App##{name}()V"))
      ids = get_in(entry.attributes, ["calls", methods[caller].id])
      ids && Enum.sort(for id <- ids, keys[id] != @run, do: keys[id])
    end
  end

  defp units(field) do
    port = %{"name" => "port", "type" => "x.Port", "access" => ["private"], "annotations" => []}

    for {name, attributes} <- [
          {"x.Port", %{"kind" => "interface"}},
          {"x.A", %{"interfaces" => ["x.Port"]}},
          {"x.B", %{"interfaces" => ["x.Port"]}},
          {"x.App", %{}},
          {"x.Sender", %{"fields" => [Map.merge(port, field)]}},
          {"x.Low", %{"super" => "x.Sender"}},
          {"x.High", %{"super" => "x.Sender"}}
        ],
        into: %{},
        do: {name, Element.new("unit", "s", name, name: name, attributes: attributes)}
  end

  defp method(key, {nodes, more}, units) do
    [class, name] = String.split(key, "#")
    flow = %{"control_flow" => %{"nodes" => [%{"kind" => "initial"} | nodes || []]}}
    attributes = Map.merge(if(nodes, do: flow, else: %{"access" => ["abstract"]}), more)
    Element.new("function", "s", key, name: name, parent: units[class].id, attributes: attributes)
  end

  defp method(key, nodes, units), do: method(key, {nodes, %{}}, units)

  defp overrides(methods) do
    for {key, m} <- methods,
        {above, over} <- methods,
        key != above and tail(key) == tail(above),
        above == @run or (above =~ "x.Sender" and key =~ ~r/Low|High/),
        do: Link.new("overrides", m.id, over.id)
  end

  defp out({_key, m}, methods) do
    for %{"method" => key} = n <- get_in(m.attributes, ["control_flow", "nodes"]) || [],
        {to, extra} <-
          [
            {key, Map.take(n, ["dispatch"])}
            | for(k <- n["handed"] || [], do: {k, %{"handed" => true}})
          ],
        is_map_key(methods, to),
        uniq: true,
        do: Link.new("calls", m.id, methods[to].id, extra)
  end

  defp tail(key), do: key |> String.split("#") |> List.last()

  defp new(class, from \\ []),
    do: %{"kind" => "create", "class" => class, "method" => class <> "#<init>()V", "from" => from}

  defp call(key, on, from \\ []),
    do: %{"kind" => "call", "method" => key, "on" => on, "from" => from}

  defp run(on), do: Map.put(call(@run, on), "dispatch", true)
  defp return(value), do: %{"kind" => "return", "value" => value}

  defp write(value),
    do: %{"kind" => "write", "class" => "x.Sender", "field" => "port", "value" => value}

  defp at(i), do: %{"node" => i}
  defp takes(nodes), do: {nodes, %{"parameters" => ["x.Port"]}}

  # App.a() and App.b(), alike but for the class that they make.
  defp both(nodes), do: %{"x.App#a()V" => nodes.("x.A"), "x.App#b()V" => nodes.("x.B")}

  test "a method that gets an object runs its class for each entry" do
    send = "x.App#send(x.Port)V"
    code = both(&[new(&1), call(send, nil, [at(1)])])
    assert calls(send, Map.put(code, send, takes([run(@first)]))) == [[@a], [@b]]

    # Handed on once more, and through a branch.
    via = "x.App#via(x.Port)V"
    code = both(&[new(&1), call(via, nil, [%{"one_of" => [%{"constant" => "null"}, at(1)]}])])

    code =
      Map.merge(code, %{via => takes([call(send, nil, [@first])]), send => takes([run(@first)])})

    assert calls(send, code) == [[@a], [@b]]
  end

  test "an entry that hands over something unknown says nothing" do
    send = "x.App#send(x.Port)V"
    body = %{send => takes([run(@first)])}
    code = both(&[new(&1), call(send, nil, [at(1)])])
    unknown = %{"x.App#b()V" => [call(send, nil, [nil])]}
    assert calls(send, code |> Map.merge(unknown) |> Map.merge(body)) == [[@a], nil]

    # One of two calls for the entry.
    two = both(&[new(&1), call(send, nil, [at(1)]), call(send, nil, [nil])])
    assert calls(send, Map.merge(two, body)) == [nil, nil]

    # Only null: nothing would be left.
    null = both(fn _ -> [call(send, nil, [%{"constant" => "null"}])] end)
    assert calls(send, Map.merge(null, body)) == [nil, nil]

    # A flow that is not whole.
    flow = %{"nodes" => [run(@first)], "truncated" => true}
    cut = {[], %{"parameters" => ["x.Port"], "control_flow" => flow}}
    assert calls(send, Map.put(code, send, cut)) == [nil, nil]
  end

  @init "x.Sender#<init>()V"
  @go "x.Sender#go()V"

  test "an object keeps for each entry what the code stores in its fields" do
    sends = %{@init => takes([write(@first)]), @go => [run(@field)]}
    code = both(&[new(&1), new("x.Sender", [at(1)]), call(@go, at(2))])
    assert calls(@go, Map.merge(code, sends)) == [[@a], [@b]]

    # By a setter after it was made.
    set = "x.Sender#set(x.Port)V"
    sends = %{@init => [], set => takes([write(@first)]), @go => [run(@field)]}
    code = both(&[new(&1), new("x.Sender"), call(set, at(2), [at(1)]), call(@go, at(2))])
    assert calls(@go, Map.merge(code, sends)) == [[@a], [@b]]

    # A framework may write the field too.
    options = [field: %{"annotations" => ["x.Inject"]}]
    assert calls(@go, Map.merge(code, sends), options) == [nil, nil]
  end

  test "a method of a super class runs what the class of the object declares" do
    code = %{
      "x.App#a()V" => [new("x.Low"), call(@go, at(1))],
      "x.App#b()V" => [new("x.High"), call(@go, at(1))],
      "x.Sender#step()V" => nil,
      "x.Low#step()V" => [],
      "x.High#step()V" => [],
      @go => [Map.merge(call("x.Sender#step()V", @this), %{"this" => true, "dispatch" => true})]
    }

    assert [["x.Low#step()V", _], ["x.High#step()V", _]] = calls(@go, code)
  end

  test "what a method returns for the entry" do
    pick = "x.App#pick(x.Port)V"
    go = "x.App#go(x.Port)V"
    picks = {[return(@first)], %{"parameters" => ["x.Port"], "returns" => "x.Port"}}
    code = both(&[new(&1), call(go, nil, [at(1)])])
    body = %{pick => picks, go => takes([call(pick, nil, [@first]), run(at(1))])}
    assert calls(go, Map.merge(code, body)) == [[@a, pick], [pick, @b]]
  end

  test "what a lambda receives for the entry" do
    go = "x.App#go(x.Port)V"
    lambda = "x.App#lambda$go$0(x.Port)V"
    static = %{"access" => ["private", "static", "synthetic"], "parameters" => ["x.Port"]}
    gives = %{"lambda" => true, "receives" => [@first]}
    code = both(&[new(&1), call(go, nil, [at(1)])])

    body = %{
      go => takes([Map.merge(call(lambda, nil), gives)]),
      lambda => {[run(@first)], static}
    }

    assert calls(lambda, Map.merge(code, body)) == [[@a], [@b]]
  end

  test "a reference to a method of an object that the entry hands over" do
    go = "x.App#go(x.Port)V"
    code = both(&[new(&1), call(go, nil, [at(1)])])
    reference = Map.put(run(@first), "lambda", true)

    assert calls(go, Map.put(code, go, takes([reference]))) == [[@a], [@b]]
  end

  test "a lambda that a library runs for the entry" do
    lambda = &"x.App#lambda$#{&1}()V"
    hidden = {[], %{"access" => ["private", "static", "synthetic"]}}
    later = "x.App#later(java.lang.Runnable)V"
    both = [lambda.("a"), lambda.("b")]
    runs = &Map.put(call("java.lang.Runnable#run()V", &1), "handed", both)
    gives = &[Map.put(call(lambda.(&1), nil), "lambda", true), call(later, nil, [at(1)])]

    code = %{
      "x.App#a()V" => gives.("a"),
      "x.App#b()V" => gives.("b"),
      lambda.("a") => hidden,
      lambda.("b") => hidden,
      later => {[runs.(@first)], %{"parameters" => ["java.lang.Runnable"]}}
    }

    assert calls(later, code) == [[lambda.("a")], [lambda.("b")]]

    # On something else, any of them may run.
    other = {[runs.(@first), runs.(nil)], %{"parameters" => ["java.lang.Runnable"]}}
    assert calls(later, Map.put(code, later, other)) == [nil, nil]
  end

  test "a contract that stands for the method itself is no entry" do
    m = Element.new("function", "s", "x.App#a()V", name: "a")
    attributes = %{"contract" => %{"address" => m.key}}
    contract = Element.new("operation", "s", "java x.App#a()V", name: "a", attributes: attributes)
    links = [Link.new("exposes", m.id, contract.id)]
    assert Entries.calls([m, contract], links, CallTargets.find([m, contract], links)) == links
  end

  # The entries of three methods: only `one` runs for them alone, and each
  # of them names what it calls there.
  defp entered(attributes) do
    [one, called, send] =
      for n <- ~w(one called send), do: Element.new("function", "s", "x.App##{n}()V")

    contract = Element.new("operation", "s", "http GET /")
    expose = &Link.new("exposes", &1.id, contract.id, &2)
    entries = for calls <- attributes, do: expose.(one, calls)
    links = [expose.(called, %{"calls" => %{}}), Link.new("calls", send.id, called.id) | entries]
    by_id = Map.new([one, called, send, contract], &{&1.id, &1})
    {one.id, Entries.by_method(links, by_id, %{})}
  end

  test "what the entries of a method call is known for one that runs for them alone" do
    {one, found} = entered([%{"calls" => %{"send" => ["a"]}}])
    assert found == %{one => %{"send" => ["a"]}}

    # Two entries: what either calls, and all where one says nothing.
    both = [%{"calls" => %{"send" => ["a"], "x" => ["y"]}}, %{"calls" => %{"send" => ["b"]}}]
    assert {^one, %{^one => %{"send" => sent} = calls}} = entered(both)
    assert {Enum.sort(sent), map_size(calls)} == {["a", "b"], 1}
    assert {^one, %{}} = entered([%{"calls" => %{}}, %{}])
    assert elem(entered([%{"calls" => %{}}, %{}]), 1) == %{}
  end

  test "the calls behind a method are those that serve its entries" do
    calls = %{"one" => ["send"], "send" => ["a", "b", "c"], "a" => ["one"], "b" => ["d"]}

    assert Entries.behind(%{"one" => %{"send" => ["a"]}}, calls, %{"send" => ["c"]}) == %{
             "one" => %{"one" => ["send"], "send" => ["a", "c"], "a" => ["one"], "c" => []}
           }
  end
end
