# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapReach.OrderTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias SdmapReach.Order
  alias SdmapSdk.Link

  defp call(method, line, more \\ %{}),
    do: Map.merge(%{"kind" => "call", "method" => method, "line" => line}, more)

  defp flow(calls),
    do: %{"nodes" => [%{"kind" => "initial"}] ++ calls ++ [%{"kind" => "final"}], "edges" => []}

  defp link(type, to, attributes \\ %{}), do: Link.new(type, "from", to, attributes)

  # The steps as `{type, to}`, ordered by the flow; a call is to the method
  # with its id as key.
  defp ordered(links, flow) do
    for {l} <- Order.in_order(Enum.map(links, &{&1}), flow, & &1), do: {l.type, l.to}
  end

  defp to("calls", to), do: to
  defp to(_type, to), do: "+#{to}"

  describe "Order.in_order/3" do
    test "a call stands at its first node, a use at its lines, a use without lines at the end" do
      flow = flow([call("jdbc", 10), call("a", 11), call("jdbc", 12), call("b", 13)])

      links = [
        link("calls", "a", %{"order" => 0}),
        link("calls", "b", %{"order" => 1}),
        link("publishes", "reply"),
        link("writes", "t1", %{"lines" => [10]}),
        link("reads", "t2", %{"lines" => [12]})
      ]

      assert ordered(links, flow) == [
               {"writes", "t1"},
               {"calls", "a"},
               {"reads", "t2"},
               {"calls", "b"},
               {"publishes", "reply"}
             ]
    end

    test "a node stands behind what runs at it, a lambda's where the lambda runs" do
      flow =
        flow([
          call("a", 10),
          call("body", 11, %{"lambda" => true}),
          call("run", 11, %{"from" => [%{"node" => 2}]}),
          call("b", 12)
        ])

      proceed = &%{"kind" => "proceed", "nodes" => [&1]}
      at = &Order.proceeds(%{"control_flow" => flow, "steps" => Enum.map(&1, proceed)})
      assert {at.([1]), at.([2]), at.([2, 4]), at.([])} == {1, 3, 3, nil}
      assert Order.proceeds(%{"control_flow" => flow}) == nil

      steps = [{link("calls", "a")}, {link("calls", "body")}, {link("calls", "b")}]
      order = Order.in_order(steps ++ [{{:node, 3}}], flow, & &1)
      assert [_, _, {{:node, 3}}, {%{to: "b"}}] = order

      # The rest of a line does what else the line does, not the node itself.
      flow = flow([call("go", 7), call("w", 7)])
      steps = [{link("calls", "w")}, {link("writes", "t", [7])}, {{:node, 1}}]
      assert [{{:node, 1}}, {_}, {_}] = Order.in_order(steps, flow, & &1)
    end

    test "what a method calls behind the last place where it goes on, each once" do
      flow = flow(for {key, i} <- Enum.with_index(~w(a go b a go c a c)), do: call(key, i))
      steps = [%{"kind" => "proceed", "nodes" => [2]}, %{"kind" => "proceed", "nodes" => [5]}]
      assert Order.behind(%{"control_flow" => flow, "steps" => steps}) == ["c", "a"]
      assert Order.behind(%{"control_flow" => flow, "steps" => []}) == []
      assert Order.behind(%{"control_flow" => flow}) == []
    end

    test "a lambda stands at the node where it runs, if it names one" do
      map = call("map", 10, %{"from" => [%{"node" => 1}]})

      flow =
        flow([
          call("a", 10, %{"lambda" => true, "runs" => 4}),
          map,
          call("b", 11),
          call("end", 12)
        ])

      links = [link("calls", "a", %{"order" => 0}), link("calls", "b", %{"order" => 1})]

      assert ordered(links, flow) == [{"calls", "b"}, {"calls", "a"}]
      assert Order.calls_to(flow, "a") == [4]
    end

    test "a call that no node makes stands at its lines, or else behind the call before it" do
      flow = flow([call("a", 10), call("jdbc", 11), call("helper", 12), call("jdbc", 13)])

      links = [
        link("calls", "a", %{"order" => 0}),
        link("calls", "woven", %{"order" => 1}),
        link("calls", "through", %{"order" => 2, "lines" => [12]}),
        link("writes", "t1", %{"lines" => [11]}),
        link("writes", "t2", %{"lines" => [13]})
      ]

      assert ordered(links, flow) == [
               {"calls", "a"},
               {"calls", "woven"},
               {"writes", "t1"},
               {"calls", "through"},
               {"writes", "t2"}
             ]
    end

    test "a step at its line stands at the call of that line that does it" do
      # 10: helper(a(),
      # 11:        b());            the call of `helper` has line 10
      # 12: jdbc.update(c());
      # 13: wrap(d(other()));
      # 14: more(size(), e());
      # 15: f(); g();
      flow =
        [{"a", 10}, {"b", 11}, {"helper", 10}, {"c", 12}, {"jdbc", 12}, {"other", 13}] ++
          [{"d", 13}, {"wrap", 13}, {"size", 14}, {"e", 14}, {"more", 14}, {"f", 15}, {"g", 15}]

      flow = flow(for {method, line} <- flow, do: call(method, line))
      # `helper`, `other` and `more` are hidden: a view gives what they
      # call the line of their call.
      through = %{"through" => 10, "through2" => 13, "through3" => 14}

      calls =
        for {to, i} <- Enum.with_index(~w(a b through c through2 d e through3 f g)) do
          lines = for line <- List.wrap(through[to]), into: %{}, do: {"lines", [line]}
          link("calls", to, Map.put(lines, "order", i))
        end

      uses =
        for {to, line} <- [t1: 10, t2: 12, t3: 15], do: link("writes", to, %{"lines" => [line]})

      assert for({type, to} <- ordered(calls ++ uses, flow), do: to(type, to)) ==
               ~w(a b through +t1 c +t2 through2 d e through3 f +t3 g)
    end

    test "the body of a lambda stands where the lambda is used, also as one of several values" do
      used = %{"on" => %{"node" => 1}}
      given = %{"from" => [nil, %{"one_of" => [%{"node" => 2}, %{"constant" => nil}]}]}

      flow =
        flow([
          call("body", 10, %{"lambda" => true}),
          call("other", 11, %{"lambda" => true}),
          call("a", 12),
          call("Runnable#run", 13, used),
          call("b", 14),
          call("submit", 15, given),
          call("kept", 16, %{"lambda" => true})
        ])

      assert Order.calls_to(flow, "body") == [4]
      assert Order.calls_to(flow, "other") == [6]
      assert Order.calls_to(flow, "kept") == [7]

      links =
        for {to, i} <- Enum.with_index(~w(body other a b)), do: link("calls", to, %{"order" => i})

      assert ordered(links, flow) == for(to <- ~w(a body b other), do: {"calls", to})
    end

    test "a method handed to code outside the map stands at the node that hands it over" do
      create = %{"kind" => "create", "class" => "Task", "method" => "new", "line" => 10}
      execute = call("execute", 12, %{"from" => [%{"node" => 1}], "handed" => ["run"]})
      flow = flow([create, call("jdbc", 11), execute, call("b", 13)])

      links = [
        link("calls", "new", %{"order" => 0}),
        link("calls", "run", %{"order" => 1, "handed" => true}),
        link("calls", "b", %{"order" => 2}),
        link("writes", "t1", %{"lines" => [11]}),
        link("reads", "t2", %{"lines" => [12]})
      ]

      # Behind what the call itself does: the query reads, then the rows are mapped.
      assert ordered(links, flow) ==
               [
                 {"calls", "new"},
                 {"writes", "t1"},
                 {"reads", "t2"},
                 {"calls", "run"},
                 {"calls", "b"}
               ]

      assert Order.calls_to(flow, "run") == [3]
    end

    test "code that the compiler repeats stands at its last copy" do
      # try { jdbc(10); a(11); } catch { jdbc(13); } finally { jdbc(15); audit(16); }
      flow =
        flow([
          call("jdbc", 10),
          call("a", 11),
          call("jdbc", 15),
          call("audit", 16),
          call("jdbc", 13),
          call("jdbc", 15),
          call("audit", 16),
          call("jdbc", 15),
          call("audit", 16)
        ])

      links = [
        link("calls", "a", %{"order" => 0}),
        link("calls", "audit", %{"order" => 1}),
        link("writes", "finally", %{"lines" => [15]}),
        link("writes", "catch", %{"lines" => [13]}),
        link("writes", "try", %{"lines" => [10]})
      ]

      assert ordered(links, flow) == [
               {"writes", "try"},
               {"calls", "a"},
               {"writes", "catch"},
               {"writes", "finally"},
               {"calls", "audit"}
             ]
    end

    test "steps at the same place and steps of a method without nodes keep their order" do
      links = [link("writes", "t2", %{"lines" => [10]}), link("reads", "t1", %{"lines" => [10]})]
      assert ordered(links, flow([call("jdbc", 10)])) == [{"writes", "t2"}, {"reads", "t1"}]
      assert ordered(links, nil) == [{"writes", "t2"}, {"reads", "t1"}]
      assert ordered(links, %{"truncated" => true}) == [{"writes", "t2"}, {"reads", "t1"}]
    end

    property "steps that have a place come in the order of the code, however they are given" do
      calls = for i <- 1..8, do: call("m#{i}", 10 + i)
      links = for i <- 1..8, do: link("calls", "m#{i}", %{"order" => i})
      uses = for i <- 1..8, do: link("writes", "t#{i}", %{"lines" => [10 + i]})

      expected =
        for i <- 1..8,
            type <- ["calls", "writes"],
            do: {type, if(type == "calls", do: "m#{i}", else: "t#{i}")}

      check all(shuffled <- StreamData.constant(uses) |> StreamData.map(&Enum.shuffle/1)) do
        assert ordered(links ++ shuffled, flow(calls)) == expected
      end
    end
  end
end
