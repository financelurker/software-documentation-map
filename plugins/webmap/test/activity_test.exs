# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapWebmap.ActivityTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias SdmapSdk.Element
  alias SdmapWebmap.Activity
  alias SdmapWebmap.Activity.Aspects

  # A bean Svc (number 10, class 1) with a helper (4) and a behaviour (5),
  # a bean Repo (11, class 2) with save() (3), a class Item (6) that is no
  # bean, and a table (7) that the helper reads.
  defp env do
    svc =
      Element.new("unit", "s", "com.x.Svc",
        name: "Svc",
        attributes: %{
          "fields" => [
            %{"name" => "repo", "type" => "com.x.Repo"},
            %{"name" => "count", "type" => "int"},
            %{"name" => "entry", "type" => "java.util.Map$Entry"}
          ]
        }
      )

    repo = Element.new("unit", "s", "com.x.Repo", name: "Repo")
    item = Element.new("unit", "s", "com.x.Item", name: "Item")
    save = Element.new("function", "s", "com.x.Repo#save()V", name: "save()", parent: repo.id)
    helper = Element.new("function", "s", "com.x.Svc#helper()V", name: "helper()", parent: svc.id)
    run = Element.new("function", "s", "com.x.Svc#run()V", name: "run()", parent: svc.id)
    table = Element.new("dataset", "s", "owners", name: "owners")
    bean_svc = Element.new("component", "s", "svc", name: "SvcBean")
    bean_repo = Element.new("component", "s", "repo", name: "RepoBean")

    numbered = [
      {svc, 1},
      {repo, 2},
      {save, 3},
      {helper, 4},
      {run, 5},
      {item, 6},
      {table, 7},
      {bean_svc, 10},
      {bean_repo, 11}
    ]

    elements = Enum.map(numbered, &elem(&1, 0))

    %{
      by_key: for(e <- elements, e.type in ["unit", "function"], into: %{}, do: {e.key, e}),
      by_id: Map.new(elements, &{&1.id, &1}),
      numbers: Map.new(numbered, fn {e, n} -> {e.id, n} end),
      ids: Map.new(numbered, fn {e, n} -> {n, e.id} end),
      beans: %{1 => 10, 2 => 11},
      behaviours: MapSet.new([run.id]),
      roots: MapSet.new(["com.x"]),
      calls: %{helper.id => [[3, 2, 11]]},
      links: %{4 => [["out", 7, "queries", 0]]}
    }
  end

  defp method(flow, attributes \\ %{}) do
    Element.new("function", "s", "com.x.Svc#m()V",
      name: "m()",
      attributes: Map.merge(%{"control_flow" => flow}, attributes)
    )
  end

  # A straight flow through these nodes, between an initial and a final node.
  defp straight(nodes) do
    all = [%{"kind" => "initial"}] ++ nodes ++ [%{"kind" => "final"}]

    %{
      "nodes" => all,
      "edges" => for(i <- 0..(length(all) - 2), do: %{"from" => i, "to" => i + 1}),
      "regions" => [],
      "truncated" => false
    }
  end

  defp call(key, line), do: %{"kind" => "call", "method" => key, "line" => line}

  test "a method without control flow has no activity" do
    assert Activity.build(Element.new("function", "s", "k", attributes: %{}), env(), 10) == nil
  end

  test "leaves out the code behind a call that never returns" do
    [exit, save] = [call("java.lang.System#exit(I)V", 1), call("com.x.Repo#save()V", 2)]
    edges = [%{"from" => 0, "to" => 1}, %{"from" => 1, "to" => 3}]
    a = Activity.build(method(%{straight([exit, save]) | "edges" => edges}), env(), 10)

    assert Enum.map(a["nodes"], &hd/1) == ["initial", "internal", "final"]
    assert a["edges"] == [[0, 1, nil], [1, 2, nil]]
  end

  test "calls of other beans and of behaviours are actions; helpers and the JDK fold into one step" do
    flow =
      straight([
        call("com.x.Repo#save()V", 1),
        call("com.x.Svc#helper()V", 2),
        call("java.util.List#add(Ljava/lang/Object;)Z", 3),
        call("java.util.HashMap#<init>()V", 4) |> Map.put("constructor", true),
        call("com.x.Svc#run()V", 5),
        call("com.x.Item#size()I", 6)
      ])

    a = Activity.build(method(flow), env(), 10)

    assert a["nodes"] == [
             ["initial", nil, nil, nil, [], [], nil],
             ["action", 1, "RepoBean.save()", 3, [], [], [nil, []]],
             [
               "internal",
               2,
               nil,
               nil,
               [],
               [],
               [
                 ["helper()", "List.add()", "new HashMap()"],
                 ["RepoBean", "owners"],
                 # helper() has no control flow: the map ends there; not
                 # so at the JDK.
                 [
                   ["helper()", nil, [], "no code"],
                   ["List.add()", nil, []],
                   ["new HashMap()", nil, []]
                 ],
                 []
               ]
             ],
             ["action", 5, "run()", 5, [], [], [nil, []]],
             # Item has no size() in the map.
             [
               "internal",
               6,
               nil,
               nil,
               [],
               [],
               [["Item.size()"], [], [["Item.size()", nil, [], "unresolved"]], []]
             ],
             ["final", nil, nil, nil, [], [], nil]
           ]

    assert a["edges"] == [[0, 1, nil], [1, 2, nil], [2, 3, nil], [3, 4, nil], [4, 5, nil]]
  end

  # env() with an interface Api (20) whose run() (21) Repo (22, a bean's)
  # and Item (23, no bean) implement.
  test "a loop over elements is one loop node, without the calls that walk the elements" do
    each = %{"element" => "java.util.Map$Entry", "variable" => "e", "over" => "entrySet()"}

    flow = %{
      "nodes" => [
        %{"kind" => "initial"},
        call("java.util.Set#iterator()Ljava/util/Iterator;", 3),
        %{"kind" => "merge"},
        call("java.util.Iterator#hasNext()Z", 3),
        %{"kind" => "decision", "condition" => "hasNext()", "for_each" => each, "line" => 3},
        %{"kind" => "read", "class" => "com.x.Svc", "field" => "repo", "line" => 3},
        call("java.util.Iterator#next()Ljava/lang/Object;", 3),
        call("com.x.Repo#save()V", 4),
        %{"kind" => "return", "line" => 5},
        %{"kind" => "final"}
      ],
      "edges" => [
        %{"from" => 0, "to" => 1},
        %{"from" => 1, "to" => 2},
        %{"from" => 2, "to" => 3},
        %{"from" => 3, "to" => 4},
        %{"from" => 4, "to" => 5, "guard" => "true"},
        %{"from" => 4, "to" => 8, "guard" => "false"},
        %{"from" => 5, "to" => 6},
        %{"from" => 6, "to" => 7},
        %{"from" => 7, "to" => 2},
        %{"from" => 8, "to" => 9}
      ],
      "regions" => [],
      "truncated" => false
    }

    steps = %{
      "steps" => [
        %{"layer" => "java", "kind" => "iteration", "head" => 4, "nodes" => [1, 2, 3, 4, 6]}
      ]
    }

    a = Activity.build(method(flow, steps), env(), 10)

    assert a["nodes"] == [
             ["initial", nil, nil, nil, [], [], nil],
             ["loop", 3, "↻ for each Map.Entry e in entrySet()", nil, [], [], nil],
             ["action", 4, "RepoBean.save()", 3, [], [], [nil, []]],
             ["return", 5, nil, nil, [], [], nil]
           ]

    assert a["edges"] == [[0, 1, nil], [1, 2, nil], [1, 3, "done"], [2, 1, nil]]

    # Without names from the code: no type, variable or source.
    bare = put_in(flow, ["nodes", Access.at(4), "for_each"], %{})

    assert ["loop", 3, "↻ for each element", nil, [], [], nil] in Activity.build(
             method(bare, steps),
             env(),
             10
           )["nodes"]
  end

  # A lambda body of Svc on `line` that calls Repo.save().
  defp with_lambda(e, name, line) do
    body =
      Element.new("function", "s", "com.x.Svc#" <> name <> "()V",
        name: name <> "()",
        parent: e.by_key["com.x.Svc"].id,
        attributes: %{
          "access" => ["private", "static", "synthetic"],
          "control_flow" => straight([call("com.x.Repo#save()V", line)])
        }
      )

    {%{e | by_key: Map.put(e.by_key, body.key, body), by_id: Map.put(e.by_id, body.id, body)},
     body}
  end

  defp ref(key, line), do: %{"kind" => "call", "method" => key, "lambda" => true, "line" => line}

  # The node with the results of the nodes numbered `nodes` as arguments.
  defp from(node, nodes), do: Map.put(node, "from", for(i <- nodes, do: %{"node" => i}))

  # The null check at node `i` that the compiler adds.
  defp mechanics(i),
    do: %{"steps" => [%{"layer" => "java", "kind" => "mechanics", "nodes" => [i]}]}

  test "lambdas and method references are chips of the call that gets them, after it" do
    {e, body} = with_lambda(env(), "lambda$m$0", 1)
    e = Map.put(e, :files, %{e.by_key["com.x.Repo#save()V"].id => "repofile"})

    flow =
      straight([
        # Optional.map(() -> repo.save())
        ref(body.key, 1),
        call("java.util.Optional#map(Ljava/util/function/Function;)Ljava/util/Optional;", 1)
        |> from([1]),
        # future.thenApply(repo::save): javac reads repo and checks it for null.
        %{"kind" => "read", "class" => "com.x.Svc", "field" => "repo", "line" => 2},
        call("java.util.Objects#requireNonNull(Ljava/lang/Object;)Ljava/lang/Object;", 2),
        ref("com.x.Repo#save()V", 2),
        call(
          "java.util.concurrent.CompletableFuture#thenApply(Ljava/util/function/Function;)Ljava/util/concurrent/CompletableFuture;",
          2
        )
        |> from([5])
      ])

    lambda_key = Activity.key(body, e)

    assert [
             _,
             [
               "internal",
               1,
               nil,
               nil,
               [],
               [],
               [
                 ["Optional.map(λ:1)", "CompletableFuture.thenApply(Repo::save)"],
                 [],
                 [
                   ["Optional.map(λ:1)", ^lambda_key, []],
                   ["CompletableFuture.thenApply(Repo::save)", nil, [], "no code"]
                 ],
                 []
               ]
             ],
             _
           ] = Activity.build(method(flow, mechanics(4)), e, 10)["nodes"]
  end

  test "a lambda stands where the method calls it, and is possible if it is only kept, not if it never runs" do
    {e, body} = with_lambda(env(), "lambda$m$0", 1)

    labels = fn nodes ->
      for [_, _, _, _, _, _, [_, _, steps | _]] <-
            Activity.build(method(straight(nodes)), e, 10)["nodes"],
          [label | _] <- steps,
          do: label
    end

    other = call("java.util.List#clear()V", 2)
    run = Map.put(call(body.key, 3), "on", %{"node" => 1})
    assert labels.([ref(body.key, 1), other, run]) == ["List.clear()", "λ:1"]

    either = %{run | "method" => "java.lang.Runnable#run()V"} |> Map.put("handed", [body.key])
    assert labels.([ref(body.key, 1), other, either]) == ["List.clear()", "Runnable.run()", "λ:1"]

    kept = Map.put(ref(body.key, 1), "kept", true)
    assert labels.([kept, other]) == ["λ:1 (possible)", "List.clear()"]

    add = call("java.util.List#add(Ljava/lang/Object;)Z", 1) |> from([1])
    assert labels.([kept, add]) == ["List.add(λ:1)", "λ:1 (possible)"]

    # Without a link to its code, nothing can run it.
    linked = &Map.put(e, :handed, MapSet.new(&1))
    build = &Activity.build(method(straight([kept, other])), &1, 10)["nodes"]
    from = method(straight([])).id
    assert [_, [_, _, _, _, _, _, [_, _, [chip | _] | _]] | _] = build.(linked.([]))
    assert chip == ["λ:1", nil, []]
    assert build.(linked.([{from, body.id}])) == build.(e)
  end

  test "a function handed to a call is written as its language does, else in a general form" do
    label = fn node ->
      flow = straight([node, from(call("Enum#map/2", 3), [1])])

      [_, ["internal", 3, _, _, _, _, [[text] | _]], _] =
        Activity.build(method(flow), env(), 10)["nodes"]

      text
    end

    reference = ref("My.Rows#row/1", 3)
    assert label.(Map.put(reference, "text", "&Rows.row/1")) == "Enum.map/2(&Rows.row/1)"
    assert label.(ref("My.Rows#row()V", 3)) == "Enum.map/2(Rows::row)"
  end

  # The step `chain` of a language that nobody knows.
  defp chain(nodes, operators, more \\ %{}) do
    %{"layer" => "x", "kind" => "chain", "nodes" => nodes, "elements" => "many"}
    |> Map.put("operators", operators)
    |> Map.merge(more)
  end

  test "a chain of operators is one pipeline, whatever language wrote it" do
    {e, body} = with_lambda(env(), "lambda$m$0", 2)

    flow =
      straight([
        call("lang/list#each/1", 1),
        %{"kind" => "read", "class" => "com.x.Svc", "field" => "limit", "line" => 1},
        ref(body.key, 2),
        call("lang/list#only/2", 2),
        %{"kind" => "call", "method" => "lang/list#x/2", "arguments" => ["7", nil], "line" => 3},
        call("lang/list#all/1", 3)
      ])

    item = %{"elements" => "many", "type" => "com.x.Item"}

    steps =
      chain(
        [1, 2, 3, 4, 5, 6],
        [
          Map.merge(item, %{"node" => 4, "nodes" => [2, 3], "does" => "keep_if"}),
          %{"node" => 5},
          %{"node" => 6, "does" => "collect_list", "type" => "a.List<com.x.Item$Id>"}
        ],
        %{"type" => "com.x.Item", "later" => true}
      )

    inner = %{chain([4], [%{"node" => 4}]) | "layer" => "w"}
    lambda_key = Activity.key(body, e)

    # The inner chain is part of the outer one.
    assert [_, node, _] =
             Activity.build(method(flow, %{"steps" => [steps, inner]}), e, 10)["nodes"]

    assert ["pipeline", 1, "↻ for each Item, as it arrives", nil, ["limit"], [], data] = node

    assert [
             "Item [*]",
             [
               ["keep if", [["lam", "λ:2"]], _, "Item [*]", nil, ^lambda_key, nil, _],
               ["x/2", [["const", "7"]], "", "…", "code", nil, nil, _],
               ["collect into a list", [], "", "List<Item.Id>", nil, nil, nil, _]
             ],
             _effects
           ] = data
  end

  test "a pipeline names the limits and errors of its operators and what they receive" do
    flow = straight([%{"kind" => "create", "class" => "a.Gone", "line" => 1}, call("l#a", 1)])
    price = %{"type" => "a.Price"}

    shown = fn operator, more ->
      steps = [chain([1, 2], [Map.merge(%{"node" => 2, "nodes" => [1]}, operator)], more)]
      nodes = Activity.build(method(flow, %{"steps" => steps}), env(), 10)["nodes"]
      assert [_, ["pipeline", 1, header, nil, [], [], [into, [step], []]], _] = nodes
      {header, into, Enum.take(step, 5) ++ [Enum.at(step, 6)]}
    end

    assert shown.(
             %{"does" => "if_none_instead", "fails" => true, "elements" => "one"},
             Map.merge(price, %{"elements" => "optional", "later" => true})
           ) ==
             {"one Price or none, later", "Price [0..1]",
              ["if none, fail with", [["err", "Gone"]], "", "…", "err", nil]}

    wait = %{"does" => "call_and_wait_at_once", "limit" => 4, "receives" => "many"}

    assert {_, "…",
            ["call and wait, up to 4 at once", _, _, "Price [*]", nil, "receive Price [*]"]} =
             shown.(wait |> Map.merge(price) |> Map.put("elements", "many"), %{})

    for {operator, label} <- [
          {%{"does" => "batch", "limit" => 100}, "group into batches of 100"},
          {%{"does" => "take_first", "limit" => 3}, "take the first 3"},
          {%{"does" => "on_error_return", "error" => "Late"}, "on Late, return"},
          {%{"does" => "on_error_instead"}, "on error, instead"}
        ] do
      assert {"one element", _, [^label | _]} = shown.(operator, %{"elements" => "one"})
    end

    assert {_, _, [_, _, _, "no result" | _]} =
             shown.(%{"does" => "for_each", "elements" => "none"}, %{})
  end

  test "a call of another bean among the arguments splits a chain" do
    flow =
      straight([
        call("l#source", 1),
        call("l#first", 1),
        call("com.x.Repo#save()V", 2),
        call("l#second", 3)
      ])

    order = %{"elements" => "optional", "type" => "a.Order"}

    steps = [
      chain([1, 2, 3, 4], [
        Map.merge(order, %{"node" => 2, "does" => "transform"}),
        %{"node" => 4, "nodes" => [3], "does" => "if_none"}
      ])
    ]

    assert [
             _,
             ["pipeline", 1, "↻ for each element", _, _, _, ["…", [["transform with" | _]], _]],
             ["action", 2 | _],
             ["pipeline", 3, "one Order or none", _, _, _, ["Order [0..1]", [last], _]],
             _
           ] = Activity.build(method(flow, %{"steps" => steps}), env(), 10)["nodes"]

    assert ["if none, use", [] | _] = last
  end

  test "a call of the application among the arguments of an operator is named and opens" do
    {e, helper} = with_lambda(env(), "fallback", 2)
    flow = straight([call(helper.key, 1), call("l#other", 1)])
    steps = [chain([1, 2], [%{"node" => 2, "nodes" => [1], "does" => "if_none_instead"}])]

    assert [_, ["pipeline", 1, _, _, _, _, [_, [step], _]], _] =
             Activity.build(method(flow, %{"steps" => steps}), e, 10)["nodes"]

    opens = Activity.key(helper, e)
    assert ["if none, use instead", [["ref", "fallback()"]], _, "…", nil, ^opens | _] = step
  end

  test "creating an anonymous class of the application opens the methods it declares" do
    e = env()

    anon =
      Element.new("unit", "s", "com.x.Svc$1",
        name: "1",
        attributes: %{"interfaces" => ["java.lang.Runnable"]}
      )

    run =
      Element.new("function", "s", "com.x.Svc$1#run()V",
        name: "run()",
        parent: anon.id,
        attributes: %{"control_flow" => straight([call("com.x.Repo#save()V", 2)])}
      )

    init =
      Element.new("function", "s", "com.x.Svc$1#<init>(Lcom/x/Svc;)V",
        parent: anon.id,
        attributes: %{"kind" => "constructor"}
      )

    new = [anon, run, init]

    e =
      %{
        e
        | by_key: Map.merge(e.by_key, Map.new(new, &{&1.key, &1})),
          by_id: Map.merge(e.by_id, Map.new(new, &{&1.id, &1}))
      }
      |> Map.put(:classes, %{anon.id => "c-anon"})

    e = Map.put(e, :anonymous, Activity.anonymous_classes(e.by_key))

    flow = straight([%{"kind" => "create", "class" => "com.x.Svc$1", "line" => 1}])
    label = "new Runnable { run() }"
    opens = ["c-anon", Activity.key(run, e)]

    assert [_, ["internal", 1, nil, nil, [], [], [[^label], [], [[^label, ^opens, []]], []]], _] =
             Activity.build(method(flow), e, 10)["nodes"]
  end

  defp dispatch_env do
    env = env()
    implementing = %{"interfaces" => ["com.x.Api"]}
    repo = %{env.by_key["com.x.Repo"] | attributes: implementing}
    item = %{env.by_key["com.x.Item"] | attributes: implementing}

    api =
      Element.new("unit", "s", "com.x.Api", name: "Api", attributes: %{"kind" => "interface"})

    m = fn class, name, attributes ->
      Element.new("function", "s", class.key <> "#" <> name <> "()V",
        name: name <> "()",
        parent: class.id,
        attributes: attributes
      )
    end

    api_run = m.(api, "run", %{"access" => ["public", "abstract"]})
    repo_run = m.(repo, "run", %{})
    item_run = m.(item, "run", %{})
    added = [{api, 20}, {api_run, 21}, {repo, 2}, {item, 6}, {repo_run, 22}, {item_run, 23}]

    %{
      env
      | by_key: Map.merge(env.by_key, Map.new(added, fn {e, _} -> {e.key, e} end)),
        by_id: Map.merge(env.by_id, Map.new(added, fn {e, _} -> {e.id, e} end)),
        numbers: Map.merge(env.numbers, Map.new(added, fn {e, n} -> {e.id, n} end)),
        ids: Map.merge(env.ids, Map.new(added, fn {e, n} -> {n, e.id} end))
    }
    |> Map.put(:implementations, %{api_run.id => [item_run, repo_run]})
    |> indexed()
  end

  # The env with the dispatch index of its elements and implementations;
  # Repo is a bean.
  defp indexed(env) do
    represents =
      SdmapSdk.Link.new("represents", env.ids[11], env.ids[2])

    index = SdmapReach.Dispatch.index(Map.values(env.by_id), [represents], env.implementations)
    Map.put(env, :dispatch, index)
  end

  # try { a(); } finally { b(); }
  test "a finally block shows once, with a way on for each way in" do
    [a, b] = for {name, line} <- [{"a", 1}, {"b", 2}], do: call("com.y.Z##{name}()V", line)
    ends = for kind <- ["return", "throw", "final"], do: %{"kind" => kind}
    [return, throw, final] = ends

    flow = %{
      "nodes" => [%{"kind" => "initial"}, a, b, return, b, throw, final],
      "edges" =>
        for({f, t} <- [{0, 1}, {1, 2}, {2, 3}, {3, 6}, {4, 5}], do: %{"from" => f, "to" => t}),
      "regions" => [%{"nodes" => [1], "handler" => 4, "exception" => "any"}],
      "cleanups" => [%{"copies" => [[2], [4]]}],
      "truncated" => false
    }

    shown = fn flow ->
      nodes = Activity.build(method(flow), dispatch_env(), 10)["nodes"]
      Enum.count(nodes, &(inspect(&1) =~ "\"Z.b()\", nil"))
    end

    assert shown.(Map.delete(flow, "cleanups")) == 2
    assert shown.(flow) == 1

    guards =
      for [_, _, guard] <- Activity.build(method(flow), dispatch_env(), 10)["edges"], do: guard

    assert "exception" in guards
  end

  test "a dispatched call is a decision with a branch per implementation" do
    dispatched = Map.put(call("com.x.Api#run()V", 7), "dispatch", true)
    flow = straight([dispatched, call("java.util.List#clear()V", 8)])
    flow = %{flow | "regions" => [%{"nodes" => [1], "handler" => 2, "exception" => "any"}]}
    a = Activity.build(method(flow), dispatch_env(), 10)

    assert a["nodes"] == [
             ["initial", nil, nil, nil, [], [], nil],
             ["decision", 7, "Api.run()", nil, [], [], false],
             [
               "internal",
               8,
               nil,
               nil,
               [],
               [],
               [["List.clear()"], [], [["List.clear()", nil, []]], []]
             ],
             ["final", nil, nil, nil, [], [], nil],
             [
               "internal",
               7,
               nil,
               nil,
               [],
               [],
               [["Item.run()"], [], [["Item.run()", nil, [], "no code"]], []]
             ],
             ["action", 7, "RepoBean.run()", 22, [], [], [nil, []]],
             ["merge", nil, nil, nil, [], [], nil]
           ]

    assert a["edges"] == [
             [0, 1, nil],
             [1, 4, "Item"],
             [1, 5, "Repo"],
             [2, 3, nil],
             [4, 6, nil],
             [5, 6, nil],
             [6, 2, nil]
           ]

    # The branches stay in the region of the call.
    assert [[[1, 4, 5, 6], 2, "any"]] = a["regions"]

    # Without dispatch, the call stays a call of the interface method.
    plain = Activity.build(method(straight([call("com.x.Api#run()V", 7)])), dispatch_env(), 10)

    assert ["internal", 7, nil, nil, [], [], [["Api.run()"], [], _, []]] =
             Enum.at(plain["nodes"], 1)
  end

  test "a call of code of the application that opens nothing says why the map ends there" do
    env = dispatch_env()
    item_run = env.by_key["com.x.Item#run()V"]
    flowing = %{item_run | attributes: %{"control_flow" => straight([])}}

    env = %{
      env
      | by_key: Map.put(env.by_key, flowing.key, flowing),
        by_id: Map.put(env.by_id, flowing.id, flowing)
    }

    steps = fn env, nodes ->
      a = Activity.build(method(straight(nodes)), env, 10)
      for ["internal", _, _, _, _, _, [_, _, steps, _]] <- a["nodes"], step <- steps, do: step
    end

    # Code without an activity for the page: not opened.
    assert [["Item.run()", nil, [], "not opened"]] = steps.(env, [call("com.x.Item#run()V", 1)])

    # A boundary (effects of its own, no further code) shows its effects.
    boundary =
      Map.put(env, :effects, %{
        all: {{"owners", "sql", "table", "in", nil, nil}},
        by_method: %{flowing.id => {1, 1}}
      })

    assert [["Item.run()", nil, _effects]] = steps.(boundary, [call("com.x.Item#run()V", 1)])

    # A method inherited from a library type: its code is not in the map,
    # also where the call is dispatched and nothing in the map implements it.
    inherited = %{item_run | attributes: %{"inherited" => ["java.util.AbstractList"]}}

    lib_env = %{
      env
      | by_key: Map.put(env.by_key, inherited.key, inherited),
        by_id: Map.put(env.by_id, inherited.id, inherited)
    }

    dispatched = Map.put(call("com.x.Item#run()V", 1), "dispatch", true)

    for node <- [call("com.x.Item#run()V", 1), dispatched] do
      assert [["Item.run()", nil, [], "unresolved"]] = steps.(lib_env, [node])
    end

    # A library or the JDK is where the map ends as expected.
    assert [["Map.clear()", nil, []]] = steps.(env, [call("java.util.Map#clear()V", 1)])

    # Reflection runs a method that only the run tells.
    invoke =
      "java.lang.reflect.Method#invoke(Ljava/lang/Object;[Ljava/lang/Object;)Ljava/lang/Object;"

    assert [["Method.invoke()", nil, [], "reflection"]] =
             steps.(env, [Map.put(call(invoke, 1), "indirect", true)])

    # A lambda body without its code.
    {env, body} = with_lambda(env, "lambda$m$0", 1)
    body = %{body | attributes: Map.delete(body.attributes, "control_flow")}
    env = %{env | by_key: Map.put(env.by_key, body.key, body)}
    lambda = %{"kind" => "call", "method" => body.key, "lambda" => true}
    a = Activity.build(method(straight([lambda])), env, 10)
    assert ["lambda", nil, nil, nil, [], [], [nil, [], "no code"]] = Enum.at(a["nodes"], 1)
  end

  # The env with a class Task that is no bean, whose run() calls Repo.save().
  defp task_env(env) do
    task = Element.new("unit", "s", "com.x.Task", name: "Task")

    run =
      Element.new("function", "s", "com.x.Task#run()V",
        name: "run()",
        parent: task.id,
        attributes: %{"control_flow" => straight([call("com.x.Repo#save()V", 2)])}
      )

    env = %{
      env
      | by_key: Map.merge(env.by_key, %{task.key => task, run.key => run}),
        by_id: Map.merge(env.by_id, %{task.id => task, run.id => run})
    }

    {Map.put(env, :classes, %{task.id => "c-task"}), run}
  end

  test "the methods of an object handed to code outside the map are steps behind the call" do
    {env, run} = task_env(env())
    execute = call("java.util.concurrent.Executor#execute(Ljava/lang/Runnable;)V", 1)

    flow =
      straight([
        %{"kind" => "create", "class" => "com.x.Task", "line" => 1},
        Map.merge(execute, %{
          "from" => [%{"node" => 1}],
          "handed" => [run.key, "com.x.Gone#run()V"]
        })
      ])

    opens = ["c-task", Activity.key(run, env)]

    assert [_, ["internal", 1, nil, nil, [], [], [_names, [], steps, []]], _] =
             Activity.build(method(flow), env, 10)["nodes"]

    assert steps == [
             ["new Task()", nil, []],
             ["Executor.execute()", nil, []],
             ["Task::run (possible)", opens, []]
           ]
  end

  test "a constructor of the application that causes something is a call that opens it" do
    env = env()
    item = env.by_key["com.x.Item"]
    init = Element.new("function", "s", "com.x.Item#<init>()V", name: "Item()", parent: item.id)

    env = %{
      env
      | by_key: Map.put(env.by_key, init.key, init),
        by_id: Map.put(env.by_id, init.id, init)
    }

    create = %{"kind" => "create", "class" => "com.x.Item", "method" => init.key, "line" => 1}
    build = fn env -> Enum.at(Activity.build(method(straight([create])), env, 10)["nodes"], 1) end

    assert ["create", 1, "new Item", nil, [], [], nil] = build.(env)

    causing =
      Map.put(env, :effects, %{
        all: {{"owners", "sql", "table", "in", nil, nil}},
        by_method: %{init.id => {1, 1}}
      })

    assert [
             "internal",
             1,
             nil,
             nil,
             [],
             [],
             [["new Item()"], [], [["new Item()", nil, effects]], _]
           ] =
             build.(causing)

    assert [["owners", "sql", "table", "in" | _]] = effects
  end

  test "where advice goes on to what it intercepts, the call opens the methods" do
    {env, run} = task_env(env())
    step = %{"layer" => "spring", "kind" => "proceed", "nodes" => [1]}

    advice =
      method(straight([call("x.Point#proceed()Ljava/lang/Object;", 1)]), %{"steps" => [step]})

    steps = fn intercepted ->
      env = Map.put(env, :aspects, index(%{advice.id => intercepted}))

      [_, ["internal", 1, _, _, _, _, [[label] | _] = internal], _] =
        Activity.build(advice, env, 10)["nodes"]

      {label, internal |> Enum.at(2) |> Enum.drop(1)}
    end

    opens = ["c-task", Activity.key(run, env)]
    assert steps.({[run.id], 1}) == {"Point.proceed() → Task::run", [["Task::run", opens, []]]}

    assert steps.({[run.id], 12}) ==
             {"Point.proceed() → 12 methods",
              [["Task::run (possible)", opens, []], ["… 11 more methods", nil, []]]}

    assert steps.({[], 0}) == {"Point.proceed()", []}
  end

  defp index(intercepted) do
    [] |> Aspects.index(%{}) |> Map.put(:intercepted, intercepted)
  end

  test "a method reference handed to a call opens the method that runs" do
    env = dispatch_env()
    [item_run, _repo_run] = env.implementations |> Map.values() |> hd()

    flowing = %{
      item_run
      | attributes: %{"control_flow" => straight([call("com.x.Repo#save()V", 2)])}
    }

    env =
      %{
        env
        | by_key: Map.put(env.by_key, flowing.key, flowing),
          by_id: Map.put(env.by_id, flowing.id, flowing),
          implementations: Map.new(env.implementations, fn {k, _} -> {k, [flowing]} end)
      }
      |> Map.put(:classes, %{flowing.parent => "c-item"})
      |> indexed()

    reference =
      "com.x.Api#run()V" |> call(7) |> Map.put("lambda", true) |> Map.put("dispatch", true)

    opens = ["c-item", Activity.key(flowing, env)]

    nodes = fn receiver ->
      Activity.build(method(straight([reference, receiver])), env, 10)["nodes"]
    end

    # As a chip of the call that gets it.
    execute =
      from(call("java.util.concurrent.Executor#execute(Ljava/lang/Runnable;)V", 7), [1])

    assert [_, ["internal", 7, nil, nil, [], [], [_, [], [[label, ^opens, []]], []]], _] =
             nodes.(execute)

    assert label == "Executor.execute(Api::run)"

    # As an argument in a pipeline.
    for_each = call("java.util.List#forEach(Ljava/util/function/Consumer;)V", 7)

    steps = [
      chain([1, 2], [%{"node" => 2, "nodes" => [1], "does" => "for_each", "elements" => "none"}])
    ]

    flow = straight([reference, for_each])

    assert [_, ["pipeline", 7, _, nil, [], [], [_, [step], []]], _] =
             Activity.build(method(flow, %{"steps" => steps}), env, 10)["nodes"]

    assert ["for each, do", [["ref", "run()"]], "Repo.save()", _, nil, ^opens, nil, []] = step

    # What the list keeps and the call may run: one opens, several do not.
    run = call("java.lang.Runnable#run()V", 7) |> Map.put("lambda", true)
    save = "com.x.Repo#save()V"

    kept = fn handed ->
      flow = straight([run, Map.put(for_each, "handed", handed)])

      assert [_, ["pipeline", 7, _, nil, [], [], [_, [step], _]], _] =
               Activity.build(method(flow, %{"steps" => steps}), env, 10)["nodes"]

      {Enum.at(step, 2), Enum.at(step, 5)}
    end

    assert kept.([flowing.key]) == {"Item::run (possible)", opens}
    assert kept.([flowing.key, save]) == {"Item::run (possible); Repo::save (possible)", nil}
    assert kept.(["com.x.Gone#run()V"]) == {"", nil}
  end

  test "a lambda that implements the called method is a lambda branch" do
    env = dispatch_env()
    svc = env.by_key["com.x.Svc"]
    flow = straight([call("com.x.Repo#run()V", 31)])

    body =
      Element.new("function", "s", "com.x.Svc#lambda$m$0()V",
        name: "lambda$m$0()",
        parent: svc.id,
        attributes: %{"access" => ["private", "static", "synthetic"], "control_flow" => flow}
      )

    env = %{
      env
      | by_key: Map.put(env.by_key, body.key, body),
        by_id: Map.put(env.by_id, body.id, body),
        numbers: Map.put(env.numbers, body.id, 24),
        ids: Map.put(env.ids, 24, body.id),
        implementations: Map.new(env.implementations, fn {k, _} -> {k, [body]} end)
    }

    env = indexed(env)

    dispatched = Map.put(call("com.x.Api#run()V", 7), "dispatch", true)
    a = Activity.build(method(straight([dispatched])), env, 10)

    assert Enum.at(a["nodes"], 1) == ["decision", 7, "Api.run()", nil, [], [], false]
    assert [["lambda", 7 | _]] = Enum.filter(a["nodes"], &(hd(&1) == "lambda"))

    assert Enum.any?(a["edges"], &match?([1, _, "Svc λ:31"], &1))
    Enum.filter(a["edges"], &(Enum.at(&1, 0) == 1)) |> then(&[nil | &1])
  end

  test "a dispatched method reference is a decision like a call" do
    reference =
      "com.x.Api#run()V" |> call(7) |> Map.put("lambda", true) |> Map.put("dispatch", true)

    a = Activity.build(method(straight([reference])), dispatch_env(), 10)
    assert Enum.at(a["nodes"], 1) == ["decision", 7, "Api.run()", nil, [], [], false]
    assert ["action", 7, "RepoBean.run()", 22, [], [], [nil, []]] in a["nodes"]
  end

  test "a dispatched call with one implementation is a call of it" do
    env = dispatch_env()
    [_item, repo_run] = env.implementations |> Map.values() |> hd()

    env =
      indexed(%{
        env
        | implementations: Map.new(env.implementations, fn {k, _} -> {k, [repo_run]} end)
      })

    dispatched = Map.put(call("com.x.Api#run()V", 7), "dispatch", true)
    a = Activity.build(method(straight([dispatched])), env, 10)
    assert Enum.at(a["nodes"], 1) == ["action", 7, "RepoBean.run()", 22, [], [], [nil, []]]
    refute Enum.any?(a["nodes"], &match?(["decision" | _], &1))
    refute Enum.any?(a["nodes"], &match?(["merge" | _], &1))
  end

  test "a class that inherits the method it runs names the call" do
    env = dispatch_env()
    item = env.by_key["com.x.Item"]
    abstract = %{item | attributes: Map.put(item.attributes, "access", ["public", "abstract"])}
    sub = Element.new("unit", "s", "com.x.Sub", name: "Sub", attributes: %{"super" => item.key})
    [item_run, _repo_run] = env.implementations |> Map.values() |> hd()

    env =
      indexed(%{
        env
        | by_key: Map.merge(env.by_key, %{item.key => abstract, sub.key => sub}),
          by_id: Map.merge(env.by_id, %{item.id => abstract, sub.id => sub}),
          implementations: Map.new(env.implementations, fn {k, _} -> {k, [item_run]} end)
      })

    dispatched = Map.put(call("com.x.Api#run()V", 7), "dispatch", true)
    a = Activity.build(method(straight([dispatched])), env, 10)

    assert [
             "internal",
             7,
             nil,
             nil,
             [],
             [],
             [["Sub.run()"], [], [["Sub.run()", nil, [], "no code"]], []]
           ] =
             Enum.at(a["nodes"], 1)

    # A bean that inherits the method: an action of the bean.
    bean = Element.new("component", "s", "sub", name: "SubBean")

    bean_env = %{
      env
      | by_id: Map.put(env.by_id, bean.id, bean),
        numbers: Map.merge(env.numbers, %{sub.id => 30, bean.id => 31}),
        ids: Map.merge(env.ids, %{30 => sub.id, 31 => bean.id}),
        beans: Map.put(env.beans, 30, 31)
    }

    a = Activity.build(method(straight([dispatched])), bean_env, 10)

    assert ["action", 7, "SubBean.run()", 23, [], [], [nil, []]] = Enum.at(a["nodes"], 1)

    # With code in a class that is no bean: the action opens it there.
    flowing = %{item_run | attributes: %{"control_flow" => straight([])}}
    api_run = env.by_key["com.x.Api#run()V"]

    coded =
      indexed(%{
        bean_env
        | by_key: Map.put(bean_env.by_key, flowing.key, flowing),
          by_id: Map.put(bean_env.by_id, flowing.id, flowing),
          implementations: %{api_run.id => [flowing]}
      })

    a =
      Activity.build(
        method(straight([dispatched])),
        Map.put(coded, :classes, %{item.id => "c-item"}),
        10
      )

    assert ["action", 7, "SubBean.run()", 23, [], [], ["c-item", []]] = Enum.at(a["nodes"], 1)

    # Where the method runs other code for objects of Sub (see
    # `SdmapReach.Dispatch.variants/1`): the action opens its activity for Sub,
    # which its class's file holds next to its own.
    varied =
      Map.merge(coded, %{classes: %{item.id => "c-item"}, variants: %{flowing.id => [sub]}})

    a = Activity.build(method(straight([dispatched])), varied, 10)

    assert ["action", 7, "SubBean.run()", 23, [], [], ["c-item", [], "23@30"]] =
             Enum.at(a["nodes"], 1)

    assert %{"c-item" => %{"23" => _, "23@30" => _}} =
             classes = Activity.classes([flowing], varied)

    # Built by tasks, each method with the same environment, they are the same.
    in_tasks = fn methods, fun ->
      methods
      |> Task.async_stream(&fun.(&1, varied), ordered: true)
      |> Enum.map(fn {:ok, built} -> built end)
    end

    assert Activity.classes([flowing], varied, in_tasks) == classes
  end

  test "an abstract method that nothing in the map implements is a call like any other" do
    env = indexed(%{dispatch_env() | implementations: %{}})
    dispatched = Map.put(call("com.x.Api#run()V", 7), "dispatch", true)
    a = Activity.build(method(straight([dispatched])), env, 10)

    # No decision: the call is a step that says the map ends there.
    assert ["internal", 7, nil, nil, [], [], [["Api.run()"], [], steps, []]] =
             Enum.at(a["nodes"], 1)

    assert [["Api.run()", nil, [], "no code"]] = steps
    refute Enum.any?(a["nodes"], &match?(["decision" | _], &1))
    refute Enum.any?(a["edges"], &(length(&1) > 3))

    # With effects of its own (a query method of a repository), it is a
    # boundary that shows them.
    api_run = env.by_key["com.x.Api#run()V"]

    boundary =
      Map.put(env, :effects, %{
        all: {{"owners", "sql", "table", "in", nil, nil}},
        by_method: %{api_run.id => {1, 1}}
      })

    a = Activity.build(method(straight([dispatched])), boundary, 10)

    assert ["internal", 7, nil, nil, [], [], [["Api.run()"], [], [step], _]] =
             Enum.at(a["nodes"], 1)

    assert ["Api.run()", nil, [["owners", "sql", "table", "in", 0]]] = step
  end

  test "a call on a module known only at run time calls the callback it is paired with by name" do
    paired = %{"dispatch" => true, "heuristic" => true, "dynamic" => "analyze/1"}

    flow =
      straight([
        Map.merge(call("SdmapSdk.Analyzer#analyze/1", 4), paired),
        %{"kind" => "call", "dynamic" => "type/0", "line" => 5}
      ])

    a = Activity.build(method(flow), env(), 10)

    # Without a callback, the call names only the function.
    assert ["internal", 4, nil, nil, [], [], [names, [], steps, []]] = Enum.at(a["nodes"], 1)
    assert names == ["Analyzer.analyze/1() (heuristic)", "?.type/0()"]
    assert [["Analyzer.analyze/1() (heuristic)" | _], ["?.type/0()" | _]] = steps
  end

  test "a return says what it returns as its language writes it, else in a general form" do
    returned = fn node ->
      flow =
        straight([
          call("a.Config#read()V", 1),
          call("Config#read/2", 2),
          Map.put(node, "kind", "return")
        ])

      [text] =
        for ["return", nil, text | _] <- Activity.build(method(flow), env(), 10)["nodes"],
            do: text

      text
    end

    assert returned.(%{"value" => %{"node" => 2}, "text" => "read(…)"}) == "read(…)"
    assert returned.(%{"value" => %{"node" => 1}}) == "read()"
    # A name with its arity is no call that a reader would write.
    assert returned.(%{"value" => %{"node" => 2}}) == nil
  end

  test "a branch keeps internal steps apart" do
    flow = %{
      "nodes" => [
        %{"kind" => "initial"},
        call("java.util.List#size()I", 1),
        %{"kind" => "decision", "condition" => "isEmpty()", "line" => 2},
        call("java.util.List#clear()V", 3),
        %{"kind" => "decision", "computed" => true, "line" => 4},
        %{"kind" => "final"}
      ],
      "edges" => [
        %{"from" => 0, "to" => 1},
        %{"from" => 1, "to" => 2},
        %{"from" => 2, "to" => 3, "guard" => "true"},
        %{"from" => 2, "to" => 4, "guard" => "false"},
        %{"from" => 3, "to" => 4},
        %{"from" => 4, "to" => 5, "guard" => "true"},
        %{"from" => 4, "to" => 5, "guard" => "false"}
      ],
      "regions" => [],
      "truncated" => true
    }

    a = Activity.build(method(flow), env(), 10)
    kinds = for [k, _, text, _, _, _, extra] <- a["nodes"], do: {k, text, extra}

    assert kinds == [
             {"initial", nil, nil},
             {"internal", nil, [["List.size()"], [], [["List.size()", nil, []]], []]},
             {"decision", "isEmpty()", false},
             {"internal", nil, [["List.clear()"], [], [["List.clear()", nil, []]], []]},
             {"decision", nil, true},
             {"final", nil, nil}
           ]

    assert a["edges"] == [
             [0, 1, nil],
             [1, 2, nil],
             [2, 3, "true"],
             [2, 4, "false"],
             [3, 4, nil],
             [4, 5, "false"],
             [4, 5, "true"]
           ]

    assert a["truncated"] == true
  end

  test "a field is an input of the call made on it, also lines later, not of the node after it" do
    flow =
      straight([
        %{"kind" => "read", "class" => "com.x.Svc", "field" => "label", "line" => 1},
        call("org.lib.Text#trim()V", 1),
        call("com.x.Repo#save()V", 2)
        |> Map.put("on", %{"field" => "label", "of" => %{"this" => true}})
      ])

    a = Activity.build(method(flow), env(), 10)

    assert [_, ["internal", 1, _, _, [], _, _], ["action", 2, _, _, [label], _, _] | _] =
             a["nodes"]

    assert label =~ "label"
  end

  test "reads are inputs of the next node, writes outputs of the one before, other ones stay nodes" do
    flow = %{
      "nodes" => [
        %{"kind" => "initial"},
        %{"kind" => "read", "class" => "com.x.Svc", "field" => "count", "line" => 1},
        %{"kind" => "read", "class" => "com.x.Svc", "field" => "repo", "line" => 1},
        call("com.x.Repo#save()V", 1),
        %{"kind" => "write", "class" => "com.x.Svc", "field" => "entry", "line" => 2},
        %{"kind" => "decision", "condition" => "ok()", "line" => 3},
        %{"kind" => "write", "class" => "com.x.Svc", "field" => "count", "line" => 4},
        %{"kind" => "return", "line" => 5},
        %{"kind" => "final"}
      ],
      "edges" =>
        for(
          {f, t} <- [{0, 1}, {1, 2}, {2, 3}, {3, 4}, {4, 5}, {5, 6}, {5, 7}, {6, 7}, {7, 8}],
          do: %{"from" => f, "to" => t}
        ),
      "regions" => [],
      "truncated" => false
    }

    a = Activity.build(method(flow), env(), 10)

    # The read of the injected repo only names whom save() is called on.
    assert a["nodes"] == [
             ["initial", nil, nil, nil, [], [], nil],
             [
               "action",
               1,
               "RepoBean.save()",
               3,
               ["count : int"],
               ["entry : Map.Entry"],
               [nil, []]
             ],
             ["decision", 3, "ok()", nil, [], [], false],
             ["object", nil, "count : int", nil, [], [], "out"],
             ["return", 5, nil, nil, [], [], nil]
           ]

    assert a["edges"] == [[0, 1, nil], [1, 2, nil], [2, 3, nil], [2, 4, nil], [3, 4, nil]]
  end

  test "regions name the nodes they became, lambdas and creations are their own nodes" do
    {env, body} = with_lambda(env(), "lambda$m$0", 3)

    flow = %{
      "nodes" => [
        %{"kind" => "initial"},
        call("java.util.List#size()I", 1),
        call("java.util.List#clear()V", 2),
        ref(body.key, 3),
        %{"kind" => "create", "class" => "com.x.Item", "line" => 4},
        %{"kind" => "create", "class" => "java.lang.StringBuilder", "line" => 5},
        %{"kind" => "throw", "line" => 6},
        %{"kind" => "final"}
      ],
      "edges" =>
        for(
          {f, t} <- [{0, 1}, {1, 2}, {2, 3}, {3, 4}, {4, 5}, {5, 7}],
          do: %{"from" => f, "to" => t}
        ),
      "regions" => [
        %{"nodes" => [1, 2, 3], "handler" => 6, "exception" => "java.io.IOException"},
        %{"nodes" => [4], "handler" => 6, "exception" => "any"}
      ],
      "truncated" => false
    }

    a =
      Activity.build(
        method(flow, %{"parameters" => ["java.util.Map$Entry", "int"], "returns" => "com.x.Item"}),
        env,
        10
      )

    assert for([k, _, text | _] <- a["nodes"], do: {k, text}) == [
             {"initial", nil},
             {"internal", nil},
             {"lambda", nil},
             {"create", "new Item"},
             {"internal", nil},
             {"throw", nil},
             {"final", nil}
           ]

    assert a["regions"] == [[[1, 2], 5, "IOException"], [[3], 5, "any"]]
    assert a["params"] == ["Map.Entry", "int"]
    assert a["result"] == "Item"
  end

  test "a handler that catches several exceptions in the same nodes is one region" do
    flow = %{
      "nodes" => [
        %{"kind" => "initial"},
        call("java.util.List#size()I", 1),
        %{"kind" => "throw", "line" => 2},
        %{"kind" => "throw", "line" => 3},
        %{"kind" => "final"}
      ],
      "edges" => for({f, t} <- [{0, 1}, {1, 4}], do: %{"from" => f, "to" => t}),
      "regions" => [
        %{"nodes" => [1], "handler" => 2, "exception" => "java.lang.IllegalStateException"},
        %{"nodes" => [1], "handler" => 2, "exception" => "java.lang.IllegalArgumentException"},
        %{"nodes" => [1], "handler" => 3, "exception" => "java.lang.RuntimeException"},
        %{"nodes" => [1], "handler" => 3, "exception" => "any"},
        %{"nodes" => [1, 2], "handler" => 3, "exception" => "java.lang.Error"}
      ],
      "truncated" => false
    }

    a = Activity.build(method(flow), env(), 10)

    assert a["regions"] == [
             [[1], 2, "IllegalArgumentException | IllegalStateException"],
             [[1, 2], 3, "Error"],
             [[1], 3, "any"]
           ]
  end

  test "names of classes of the map's own code that the output hides stay out" do
    flow =
      straight([
        call("com.x.secret.Vault#open()V", 1),
        %{"kind" => "decision", "condition" => "ready()", "line" => 1},
        %{"kind" => "create", "class" => "com.x.secret.Key", "line" => 2},
        %{"kind" => "read", "class" => "com.x.secret.Vault", "field" => "pin", "line" => 3},
        call("org.lib.Tool#use()V", 4)
      ])

    a = Activity.build(method(flow), env(), 10)
    texts = for [_, _, text, _, ins, outs, extra] <- a["nodes"], do: {text, ins, outs, extra}
    assert {nil, [], [], [["…"], [], [["…", nil, [], "unresolved"]], []]} in texts

    assert {nil, [], [], [["…", "Tool.use()"], [], [["…", nil, []], ["Tool.use()", nil, []]], []]} in texts

    refute inspect(a) =~ "Vault"
    refute inspect(a) =~ "Key"
    refute inspect(a) =~ "pin"
  end

  test "a bean's file holds the activities its behaviours reach through helpers and lambdas" do
    e = env()
    flow = fn nodes -> %{"control_flow" => straight(nodes)} end
    svc = e.by_key["com.x.Svc"]

    # run() calls helper() and a lambda; helper() calls deep(), which calls
    # helper() again; the lambda's body calls the other bean.
    deep =
      Element.new("function", "s", "com.x.Svc#deep()V",
        name: "deep()",
        parent: svc.id,
        attributes: flow.([call("com.x.Svc#helper()V", 20)])
      )

    lambda =
      Element.new("function", "s", "com.x.Svc#lambda$run$0()V",
        name: "lambda$run$0()",
        parent: svc.id,
        attributes: Map.put(flow.([call("com.x.Repo#save()V", 30)]), "access", ["synthetic"])
      )

    helper = %{
      e.by_key["com.x.Svc#helper()V"]
      | attributes: flow.([call("com.x.Svc#deep()V", 10)])
    }

    run = %{
      e.by_key["com.x.Svc#run()V"]
      | attributes:
          flow.([
            call("com.x.Svc#helper()V", 1),
            %{"kind" => "call", "method" => lambda.key, "lambda" => true, "line" => 2},
            call("com.x.Repo#save()V", 3)
          ])
    }

    e =
      Enum.reduce([deep, lambda, helper, run], e, fn m, e ->
        %{
          e
          | by_key: Map.put(e.by_key, m.key, m),
            by_id: Map.put(e.by_id, m.id, m)
        }
      end)
      |> Map.put(:files, %{e.ids[3] => "repofile"})

    {all, _} = Activity.bean([run], e, 10)
    deep_key = Activity.key(deep, e)
    lambda_key = Activity.key(lambda, e)
    assert deep_key =~ ~r/^~[0-9a-f]{12}$/
    assert Enum.sort(Map.keys(all)) == Enum.sort(["5", "4", deep_key, lambda_key])

    assert [
             _,
             ["internal", 1, _, _, _, _, [["helper()"], _, [["helper()", "4", []]], []]],
             lambda_node,
             save,
             _
           ] =
             all["5"]["nodes"]

    assert lambda_node == ["lambda", 2, nil, nil, [], [], [lambda_key, []]]
    assert save == ["action", 3, "RepoBean.save()", 3, [], [], ["repofile", []]]

    assert [_, ["internal", 10, _, _, _, _, [_, _, [["Svc.deep()", ^deep_key, []]], []]], _] =
             all["4"]["nodes"]

    assert [_, ["internal", 20, _, _, _, _, [_, _, [["helper()", "4", []]], []]], _] =
             all[deep_key]["nodes"]

    assert [_, ["action", 30, "RepoBean.save()", 3, [], [], ["repofile", []]], _] =
             all[lambda_key]["nodes"]

    # The same in any order, and without a bean no helpers.
    assert elem(Activity.bean([run, run], e, 10), 0) == all
    assert Map.keys(elem(Activity.bean([run], e, nil), 0)) == ["5"]
  end

  test "method references are calls of the methods they name; lambda bodies always open" do
    e = env()
    svc = e.by_key["com.x.Svc"]
    save = e.by_key["com.x.Repo#save()V"]

    body =
      Element.new("function", "s", "com.x.Svc#lambda$run$0()V",
        name: "lambda$run$0()",
        parent: svc.id,
        attributes: %{
          "access" => ["private", "static", "synthetic"],
          "control_flow" => straight([call("org.lib.Kafka#send()V", 9)])
        }
      )

    e =
      %{
        e
        | by_key: Map.put(e.by_key, body.key, body),
          by_id: Map.put(e.by_id, body.id, body)
      }
      |> Map.put(:effects, %{
        all: {{"orders", "kafka", "channel", "out", nil, nil}},
        by_method: %{body.id => {1, 1}}
      })
      |> Map.put(:files, %{save.id => "repofile"})

    ref = fn key, line ->
      %{"kind" => "call", "method" => key, "lambda" => true, "line" => line}
    end

    flow =
      straight([
        # this::helper, repo::save, this::run (a behaviour), String::trim
        ref.("com.x.Svc#helper()V", 1),
        ref.("com.x.Repo#save()V", 2),
        ref.("com.x.Svc#run()V", 3),
        ref.("java.lang.String#trim()Ljava/lang/String;", 4),
        # A lambda whose body sends a message still opens.
        ref.(body.key, 5)
      ])

    run = %{e.by_key["com.x.Svc#run()V"] | attributes: %{"control_flow" => flow}}
    {all, _} = Activity.bean([run], e, 10)
    body_key = Activity.key(body, e)
    assert Map.has_key?(all, body_key)

    assert [
             _,
             ["internal", 1, nil, nil, [], [], [["helper()"], ["RepoBean", "owners"], _, []]],
             ["action", 2, "RepoBean.save()", 3, [], [], ["repofile", []]],
             ["action", 3, "run()", 5, [], [], [nil, []]],
             ["internal", 4, nil, nil, [], [], [["String.trim()"], [], _, []]],
             [
               "lambda",
               5,
               nil,
               nil,
               [],
               [],
               [^body_key, [["orders", "kafka", "channel", "out", 0]]]
             ],
             _
           ] = all["5"]["nodes"]
  end

  test "the same gRPC method in several namespaces is one effect" do
    e = env()
    svc = e.by_key["com.x.Svc"]

    ops =
      for namespace <- ["shop", "shop-eu"] do
        Element.new("operation", "s", "grpc #{namespace} g.Pricing/GetQuote",
          name: "g.Pricing/GetQuote",
          attributes: %{
            "contract" => %{"technology" => "grpc", "namespace" => namespace},
            "short_name" => "Pricing/GetQuote"
          }
        )
      end

    remote =
      Element.new("function", "s", "com.x.Svc#remote()V",
        name: "remote()",
        parent: svc.id,
        attributes: %{"control_flow" => straight([])}
      )

    by_id = Map.merge(e.by_id, Map.new([remote | ops], &{&1.id, &1}))
    links = for op <- ops, do: SdmapSdk.Link.new("requests", remote.id, op.id)
    first = ops |> Enum.map(& &1.id) |> Enum.min()

    effects = Activity.effects(links, by_id, %{})
    assert {{"g.Pricing/GetQuote", "grpc", "call", "out", nil, ^first}} = effects.all
    assert effects.by_method == %{remote.id => {0b1, 0b1}}
  end

  test "a call of a method that leaves the application by a contract names it and opens nothing" do
    e = env()
    svc = e.by_key["com.x.Svc"]
    save = e.by_key["com.x.Repo#save()V"]

    op =
      Element.new("operation", "s", "op",
        name: "GET /owners",
        attributes: %{"contract" => %{"technology" => "http"}}
      )

    table =
      Element.new("dataset", "s", "t",
        name: "owners",
        attributes: %{"contract" => %{"technology" => "sql"}, "shape" => "table"}
      )

    remote =
      Element.new("function", "s", "com.x.Svc#remote()V",
        name: "remote()",
        parent: svc.id,
        attributes: %{"control_flow" => straight([])}
      )

    by_id = Map.merge(e.by_id, %{op.id => op, table.id => table, remote.id => remote})

    # The reads of a class and the offer of an operation do not leave; a
    # contract that the output hides is "…".
    links = [
      SdmapSdk.Link.new("requests", remote.id, op.id),
      SdmapSdk.Link.new("reads", save.id, table.id),
      SdmapSdk.Link.new("writes", save.id, String.duplicate("f", 64)),
      SdmapSdk.Link.new("reads", remote.id, e.by_key["com.x.Item"].id),
      SdmapSdk.Link.new("exposes", remote.id, op.id)
    ]

    effects = Activity.effects(links, by_id, %{})
    owners = {"owners", "sql", "table", "in", "table:" <> table.id, table.id}
    hidden = {"…", nil, "other", "out", nil, nil}
    # The call names the parameters of the method that serves it.
    get = {"GET /owners", "http", "call", "out", "method:" <> remote.id, op.id}
    assert effects.all == {get, owners, hidden}
    assert effects.by_method == %{remote.id => {0b001, 0b001}, save.id => {0b110, 0b110}}

    e =
      %{e | by_key: Map.put(e.by_key, remote.key, remote), by_id: by_id}
      |> Map.put(:effects, effects)
      |> Map.put(:files, %{save.id => "repofile"})

    flow =
      straight([
        call("com.x.Repo#save()V", 1),
        %{"kind" => "decision", "condition" => "ok()", "line" => 2},
        call("com.x.Svc#remote()V", 3)
      ])

    # remote() is a helper, but a boundary: no activity of its own.
    run = %{e.by_key["com.x.Svc#run()V"] | attributes: %{"control_flow" => flow}}
    {all, _} = Activity.bean([run], e, 10)
    assert Map.keys(all) == ["5"]

    get = ["GET /owners", "http", "call", "out", 0, "method:" <> remote.id]

    assert [
             _,
             [
               "action",
               1,
               "RepoBean.save()",
               3,
               [],
               [],
               [
                 nil,
                 [
                   ["owners", "sql", "table", "in", 0, "table:" <> _],
                   ["…", nil, "other", "out", 0]
                 ]
               ]
             ],
             _,
             [
               "internal",
               3,
               _,
               _,
               _,
               _,
               [_, _, [["Svc.remote()", nil, [^get]]], [^get]]
             ],
             _
           ] = all["5"]["nodes"]
  end

  test "a call of code that several applications share has the effects of the caller's own" do
    e = env()
    save = e.by_key["com.x.Repo#save()V"]

    # Each application has its own channel of one technology and address,
    # in its namespace; the shared code publishes to both.
    channel = fn source ->
      contract = SdmapSpec.Contract.attribute("message", "bus", source, "placed")
      key = SdmapSpec.Contract.key("bus", source, "placed")
      Element.new("channel", source, key, name: "Placed", attributes: %{"contract" => contract})
    end

    [first, second] = Enum.map(~w(a b), channel)
    by_id = Map.merge(e.by_id, %{first.id => first, second.id => second})

    links = [
      SdmapSdk.Link.new("publishes", save.id, first.id),
      SdmapSdk.Link.new("publishes", save.id, second.id)
    ]

    effects = Activity.effects(links, by_id, %{})

    bit = fn c ->
      Bitwise.bsl(1, Enum.find_index(Tuple.to_list(effects.all), &(elem(&1, 5) == c.id)))
    end

    assert effects.by_method == %{save.id => {0b11, 0b11}}
    assert effects.elsewhere == %{"a" => bit.(second), "b" => bit.(first)}

    e =
      %{e | by_id: by_id, numbers: Map.merge(e.numbers, %{first.id => 20, second.id => 21})}
      |> Map.put(:effects, effects)
      |> Map.put(:files, %{save.id => "repofile"})

    # The numbers of the channels that the call of the shared code shows
    # in the activity of a method of that source.
    shown = fn source ->
      flow = straight([call("com.x.Repo#save()V", 1)])

      run = %{
        e.by_key["com.x.Svc#run()V"]
        | source: source,
          attributes: %{"control_flow" => flow}
      }

      {all, _} = Activity.bean([run], e, 10)
      [_, ["action", 1, "RepoBean.save()", 3, [], [], [nil, shown]], _] = all["5"]["nodes"]
      Enum.map(shown, &List.last/1)
    end

    assert shown.("a") == [20]
    assert shown.("b") == [21]
    # Code of a source that is none of these applications, such as the
    # shared code itself, runs in each of them.
    assert Enum.sort(shown.("s")) == [20, 21]
  end

  test "a method with effects of its own that calls further code opens" do
    e = env()
    svc = e.by_key["com.x.Svc"]

    op =
      Element.new("operation", "s", "GET /owners",
        name: "GET /owners",
        attributes: %{"contract" => %{"technology" => "http"}}
      )

    remote =
      Element.new("function", "s", "com.x.Svc#remote()V",
        name: "remote()",
        parent: svc.id,
        attributes: %{"control_flow" => straight([call("com.x.Svc#helper()V", 11)])}
      )

    by_id = Map.merge(e.by_id, %{op.id => op, remote.id => remote})
    helper = e.by_key["com.x.Svc#helper()V"]

    links = [
      SdmapSdk.Link.new("requests", remote.id, op.id),
      SdmapSdk.Link.new("calls", remote.id, helper.id)
    ]

    e =
      %{e | by_key: Map.put(e.by_key, remote.key, remote), by_id: by_id}
      |> Map.put(:effects, Activity.effects(links, by_id, %{}))
      |> Map.put(:calling, MapSet.new([remote.id]))

    run = %{
      e.by_key["com.x.Svc#run()V"]
      | attributes: %{"control_flow" => straight([call("com.x.Svc#remote()V", 1)])}
    }

    {all, _} = Activity.bean([run], e, 10)
    key = Activity.key(remote, e)
    assert Map.has_key?(all, key)
    # Its own effect stays on the node and in its activity.
    get = ["GET /owners", "http", "call", "out", 0]

    assert [_, ["internal", 1, _, _, _, _, [_, _, [["Svc.remote()", ^key, [^get]]], _]], _] =
             all["5"]["nodes"]

    assert all[key]["effects"] == [get]
  end

  test "tables that a query only joins are joins of its root's table, where that is shown" do
    e = env()
    svc = e.by_key["com.x.Svc"]
    sql = %{"contract" => %{"technology" => "sql"}, "shape" => "table"}
    table = fn name -> Element.new("dataset", "s", name, name: name, attributes: sql) end
    [product, tag, price, region] = Enum.map(~w(product tag price region), table)
    entity = Element.new("unit", "s", "com.x.Product", name: "Product")

    method = fn name ->
      Element.new("function", "s", "com.x.Svc##{name}()V",
        name: name <> "()",
        parent: svc.id,
        attributes: %{"control_flow" => straight([call("com.x.Svc#helper()V", 11)])}
      )
    end

    [find, lone] = Enum.map(~w(find lone), method)
    helper = e.by_key["com.x.Svc#helper()V"]
    via = fn path -> %{"via" => [%{"entity" => "com.x.Product", "path" => path}]} end

    links = [
      SdmapSdk.Link.new("maps", entity.id, product.id),
      # find() names the product and joins its tags and prices; the
      # region is named and joined.
      SdmapSdk.Link.new("reads", find.id, product.id),
      SdmapSdk.Link.new("reads", find.id, tag.id, via.("tags")),
      SdmapSdk.Link.new("reads", find.id, price.id, via.("prices")),
      SdmapSdk.Link.new("reads", find.id, region.id, Map.put(via.("region"), "named", true)),
      SdmapSdk.Link.new("calls", find.id, helper.id),
      # lone() joins the tags, but its root's table is not among its effects.
      SdmapSdk.Link.new("reads", lone.id, tag.id, via.("tags")),
      SdmapSdk.Link.new("calls", lone.id, helper.id)
    ]

    elements = [product, tag, price, region, entity, find, lone]
    by_id = Map.merge(e.by_id, Map.new(elements, &{&1.id, &1}))

    e =
      %{e | by_key: Map.merge(e.by_key, %{find.key => find, lone.key => lone}), by_id: by_id}
      |> Map.put(:effects, Activity.effects(links, by_id, %{}))
      |> Map.put(:calling, MapSet.new([find.id, lone.id]))

    flow = straight([call(find.key, 1), call(lone.key, 2)])
    run = %{e.by_key["com.x.Svc#run()V"] | attributes: %{"control_flow" => flow}}
    {all, _} = Activity.bean([run], e, 10)

    names = fn m ->
      for [name, "sql", "table", "in", 0 | rest] <- all[Activity.key(m, e)]["effects"],
          do: {name, Enum.at(rest, 2, 0)}
    end

    assert names.(find) == [{"product", 2}, {"region", 0}]
    assert names.(lone) == [{"tag", 0}]
  end

  test "a method of another bean that is no behaviour opens from that bean's file" do
    e = env()
    repo = e.by_key["com.x.Repo"]

    prep =
      Element.new("function", "s", "com.x.Repo#prep()V",
        name: "prep()",
        parent: repo.id,
        attributes: %{"control_flow" => straight([])}
      )

    save = %{e.by_key["com.x.Repo#save()V"] | attributes: %{"control_flow" => straight([])}}

    e =
      %{
        e
        | by_key: Map.merge(e.by_key, %{prep.key => prep, save.key => save}),
          by_id: Map.merge(e.by_id, %{prep.id => prep, save.id => save})
      }
      |> Map.put(:effects, Activity.effects([], e.by_id, %{}))
      |> Map.put(:files, %{prep.id => "repofile", save.id => "repofile"})

    flow = straight([call("com.x.Repo#save()V", 1), call("com.x.Repo#prep()V", 2)])
    run = %{e.by_key["com.x.Svc#run()V"] | attributes: %{"control_flow" => flow}}

    # Neither is built in Svc's file: both are in Repo's.
    {all, []} = Activity.bean([run], e, 10)
    assert Map.keys(all) == ["5"]
    key = Activity.key(prep, e)

    assert [
             _,
             ["action", 1, "RepoBean.save()", 3, [], [], ["repofile", []]],
             ["internal", 2, _, _, _, _, [_, _, [["Repo.prep()", ["repofile", ^key], []]], _]],
             _
           ] = all["5"]["nodes"]
  end

  # A step `creation` as an analyzer marks it.
  defp creation(nodes, parts, more \\ %{}) do
    Map.merge(
      %{"layer" => "x", "kind" => "creation", "nodes" => nodes, "parts" => parts},
      more
    )
  end

  # Any language: only the marked step says what the calls do.
  test "a marked creation is one block, its calls as anywhere else" do
    flow =
      straight([
        call("item:new/0", 1),
        call("com.x.Repo#save()V", 2),
        call("item:id/2", 2) |> Map.put("from", [%{"node" => 1}, %{"node" => 2}]),
        call("item:label/2", 3) |> Map.put("from", [%{"node" => 3}, %{"parameter" => 0}]),
        call("item:done/1", 4)
      ])

    parts = [
      %{"node" => 3, "name" => "id", "argument" => 1, "calls" => [2]},
      %{"node" => 4, "name" => "label", "argument" => 1}
    ]

    step = creation([1, 2, 3, 4, 5], parts, %{"type" => "Item", "result" => "Item"})

    a =
      Activity.build(method(flow, %{"parameter_names" => ["name"], "steps" => [step]}), env(), 10)

    assert [
             ["initial", nil, nil, nil, [], [], nil],
             [
               "creation",
               1,
               "Create Item",
               nil,
               [],
               ["Item"],
               [
                 [
                   "step",
                   "id",
                   nil,
                   [["action", 2, "RepoBean.save()", 3, [], [], _]],
                   nil,
                   [],
                   "←"
                 ],
                 ["step", "label", "name", [], nil, [], "←"]
               ]
             ],
             ["final", nil, nil, nil, [], [], nil]
           ] = a["nodes"]

    assert a["edges"] == [[0, 1, nil], [1, 2, nil]]
  end

  test "a creation has the fields it reads as inputs, and a lambda as a step" do
    this = %{"this" => true}

    flow =
      straight([
        call("item:new/0", 1),
        %{"kind" => "read", "class" => "com.x.Svc", "field" => "source", "line" => 1},
        call("source:next/1", 1) |> Map.put("on", %{"field" => "source", "of" => this}),
        call("item:id/1", 2) |> Map.put("from", [%{"node" => 3}]),
        %{"kind" => "read", "class" => "com.x.Svc", "field" => "label", "line" => 3},
        call("item:label/1", 3) |> Map.put("from", [%{"field" => "label", "of" => this}]),
        call("com.x.Svc#lambda$run$0()V", 4) |> Map.put("lambda", true),
        call("item:then/1", 4) |> Map.put("from", [%{"node" => 7}])
      ])

    parts = [
      %{"node" => 4, "name" => "id", "argument" => 0, "calls" => [3]},
      %{"node" => 6, "name" => "label", "argument" => 0},
      %{"node" => 8, "name" => "then", "argument" => 0, "calls" => [7]}
    ]

    step = creation(Enum.to_list(1..8), parts)
    a = Activity.build(method(flow, %{"steps" => [step]}), env(), 10)

    assert [_, ["creation", 1, "Create object", nil, [source], [], steps], _] = a["nodes"]
    assert source =~ "source"

    assert [
             ["step", "id", nil, [["internal" | _]], nil, [], "←"],
             ["step", "label", "label", [], nil, [], "←"],
             ["step", "then", nil, [_lambda], nil, [], "←"]
           ] = steps
  end

  test "of nested creations the outer one stands for the inner, of equal ones the later" do
    flow = straight([call("a:a/1", 1), call("a:b/1", 2), call("a:c/1", 3)])
    part = fn i, name -> %{"node" => i, "name" => name} end

    names = fn steps ->
      a = Activity.build(method(flow, %{"steps" => steps}), env(), 10)
      for ["creation", _, _, _, _, _, parts] <- a["nodes"], do: Enum.map(parts, &Enum.at(&1, 1))
    end

    inner = creation([1, 2], [part.(1, "inner")])
    outer = creation([1, 2, 3], [part.(1, "outer")])
    higher = creation([1, 2, 3], [part.(1, "higher")])
    assert names.([inner, outer]) == [["outer"]]
    assert names.([outer, higher]) == [["higher"]]
  end

  test "a loop that only adds an element to an attribute is the step of that attribute, its adder last" do
    e = env()
    builder = "com.x.Item$Builder"
    tag = "#{builder}#tag(Ljava/lang/String;)Lcom/x/Item$Builder;"
    adder = Element.new("function", "s", tag, name: "tag")
    e = %{e | by_key: Map.put(e.by_key, tag, adder)}
    each = %{"element" => "java.lang.String", "variable" => "t", "over" => "raw"}
    on = fn node, i -> Map.put(node, "on", %{"node" => i}) end

    nodes = [
      %{"kind" => "initial"},
      call("com.x.Item#builder()Lcom/x/Item$Builder;", 1),
      call("java.util.List#iterator()Ljava/util/Iterator;", 2)
      |> Map.put("on", %{"parameter" => 0}),
      %{"kind" => "merge"},
      call("java.util.Iterator#hasNext()Z", 2) |> on.(2),
      %{"kind" => "decision", "condition" => "hasNext()", "for_each" => each, "line" => 2},
      call("java.util.Iterator#next()Ljava/lang/Object;", 2) |> on.(2),
      call("java.lang.String#isBlank()Z", 3) |> on.(6),
      %{"kind" => "decision", "condition" => "!isBlank()", "line" => 3},
      call(tag, 3) |> on.(1) |> Map.put("from", [%{"node" => 6}]),
      call("com.x.Item$Builder#build()Lcom/x/Item;", 4) |> on.(1),
      %{"kind" => "final"}
    ]

    edges =
      for {f, t, g} <- [
            {0, 1, nil},
            {1, 2, nil},
            {2, 3, nil},
            {3, 4, nil},
            {4, 5, nil},
            {5, 6, "true"},
            {5, 10, "false"},
            {6, 7, nil},
            {7, 8, nil},
            {8, 3, "false"},
            {8, 9, "true"},
            {9, 3, nil},
            {10, 11, nil}
          ],
          do: if(g, do: %{"from" => f, "to" => t, "guard" => g}, else: %{"from" => f, "to" => t})

    flow = %{"nodes" => nodes, "edges" => edges, "regions" => [], "truncated" => false}

    loop = %{
      "head" => 5,
      "node" => 9,
      "name" => "tags",
      "body" => [%{"call" => 7}, %{"decision" => 8, "on" => "true", "back" => "false"}]
    }

    steps = %{
      "steps" => [
        creation(Enum.to_list(1..10), [loop], %{"type" => "com.x.Item", "result" => "com.x.Item"}),
        %{"layer" => "java", "kind" => "iteration", "head" => 5, "nodes" => [2, 3, 4, 5, 6]}
      ]
    }

    a = Activity.build(method(flow, steps), e, 10)

    assert [
             ["initial" | _],
             [
               "creation",
               1,
               "Create Item",
               nil,
               [],
               ["Item"],
               [
                 [
                   "loop",
                   "tags",
                   "+=",
                   "↻ for each String t in raw",
                   [
                     ["call", ["internal", 3, _, _, _, _, [["String.isBlank()"] | _]]],
                     ["test", "!isBlank()", "true", "false"],
                     ["call", ["internal", 3, _, _, _, _, [["Item.Builder.tag()"] | _]]]
                   ]
                 ]
               ]
             ],
             ["final" | _]
           ] = a["nodes"]

    assert a["edges"] == [[0, 1, nil], [1, 2, nil]]
  end

  test "calls that prepare a message are one step with the message as output" do
    builders = %{
      "com.g.Hello" => {"Hello", :message},
      "com.g.Hello$Builder" => {"Hello", :builder},
      "com.g.Order" => {"Order", :message},
      "com.g.Order$Builder" => {"Order", :builder}
    }

    e = Map.put(env(), :builders, builders)

    flow =
      straight([
        call("com.g.Hello#newBuilder()Lcom/g/Hello$Builder;", 1),
        call("java.lang.String#trim()Ljava/lang/String;", 2),
        call("com.g.Hello$Builder#setName(Ljava/lang/String;)Lcom/g/Hello$Builder;", 2),
        call("com.g.Hello$Builder#build()Lcom/g/Hello;", 3),
        call("com.x.Repo#save()V", 4),
        call("com.g.Order#newBuilder()Lcom/g/Order$Builder;", 5),
        call("com.g.Order$Builder#setItem(Ljava/lang/String;)Lcom/g/Order$Builder;", 5),
        call("com.g.Hello#getName()Ljava/lang/String;", 6)
      ])

    a = Activity.build(method(flow), e, 10)

    assert [
             _,
             [
               "prepare",
               1,
               "Prepare Hello",
               nil,
               [],
               ["Hello"],
               [
                 ["String.trim()"],
                 [],
                 [
                   ["Hello.newBuilder()", nil, []],
                   ["String.trim()", nil, []],
                   ["Hello.Builder.setName()", nil, []],
                   ["Hello.Builder.build()", nil, []]
                 ],
                 []
               ]
             ],
             ["action", 4, "RepoBean.save()", 3, [], [], _],
             # Without build() the step hands on the builder; a getter of
             # the message prepares nothing.
             [
               "prepare",
               5,
               "Prepare Order",
               nil,
               [],
               ["Order.Builder"],
               [["Hello.getName()"], _, _, _]
             ],
             _
           ] = a["nodes"]

    # Without builders, the same calls are internal steps.
    plain = Activity.build(method(flow), env(), 10)
    assert Enum.map(plain["nodes"], &hd/1) == ~w(initial internal action internal final)
  end

  # Svc calls two gRPC methods through stubs in its fields: GetQuote, which
  # PricingEndpoint (a bean) serves, and Reserve, which two classes serve.
  # Each request carries Basket and gives back a reply.
  defp with_requests(m) do
    stub = "com.g.PricingStub"
    e = env()
    svc = e.by_key["com.x.Svc"]
    svc = put_in(svc.attributes["fields"], [%{"name" => "pricing", "type" => stub}])

    contract = fn address ->
      Element.new("operation", "s", "grpc " <> address,
        name: "shop.v1." <> address,
        attributes: %{
          "contract" => %{"technology" => "grpc", "address" => "shop.v1." <> address},
          "short_name" => address
        }
      )
    end

    quote_op = contract.("Pricing/GetQuote")
    reserve_op = contract.("Warehouse/Reserve")
    basket = Element.new("data_type", "s", "grpc shop.v1.Basket", name: "Basket")
    reply = Element.new("data_type", "s", "grpc shop.v1.Quote", name: "Quote")
    endpoint = Element.new("unit", "s", "com.s.PricingEndpoint", name: "PricingEndpoint")
    bean = Element.new("component", "s", "pricingEndpoint", name: "PricingEndpoint")

    handler =
      Element.new("function", "s", "com.s.PricingEndpoint#getQuote(Lshop/Basket;)V",
        name: "getQuote(Basket)",
        parent: endpoint.id,
        attributes: %{"parameters" => ["shop.Basket"]}
      )

    reserve_a = Element.new("function", "s", "com.a.Store#reserve()V", name: "reserve()")
    reserve_b = Element.new("function", "s", "com.b.Store#reserve()V", name: "reserve()")

    links = [
      SdmapSdk.Link.new("requests", m.id, quote_op.id),
      SdmapSdk.Link.new("requests", m.id, reserve_op.id, %{"lines" => [4]}),
      SdmapSdk.Link.new("exposes", handler.id, quote_op.id),
      SdmapSdk.Link.new("exposes", reserve_a.id, reserve_op.id),
      SdmapSdk.Link.new("exposes", reserve_b.id, reserve_op.id),
      SdmapSdk.Link.new("carries", quote_op.id, basket.id, %{"role" => "request"}),
      SdmapSdk.Link.new("carries", quote_op.id, reply.id, %{"role" => "response"})
    ]

    new = [quote_op, reserve_op, basket, reply, endpoint, bean, handler, reserve_a, reserve_b, m]
    numbered = Enum.with_index(new, 20)
    elements = [svc | Map.values(Map.delete(e.by_id, svc.id))] ++ new
    by_id = Map.new(elements, &{&1.id, &1})

    e
    |> Map.merge(%{
      by_key: for(x <- elements, x.type in ["unit", "function"], into: %{}, do: {x.key, x}),
      by_id: by_id,
      numbers: Map.merge(e.numbers, Map.new(numbered, fn {x, n} -> {x.id, n} end)),
      ids: Map.merge(e.ids, Map.new(numbered, fn {x, n} -> {n, x.id} end)),
      beans: Map.put(e.beans, 24, 25),
      effects: Activity.effects(links, by_id, %{}),
      requests: SdmapUml.Requests.index(elements, links)
    })
  end

  test "a lambda whose body makes a request stays a node, after the call that gets it" do
    body =
      Element.new("function", "s", "com.x.Svc#lambda$m$0()V",
        name: "lambda$m$0()",
        parent: env().by_key["com.x.Svc"].id,
        attributes: %{
          "access" => ["private", "static", "synthetic"],
          "control_flow" => straight([call("org.web.Client#reserve()Lorg/web/Client$Spec;", 4)])
        }
      )

    e = with_requests(body)

    flow =
      straight([
        ref(body.key, 4),
        call("java.util.Optional#map(Ljava/util/function/Function;)Ljava/util/Optional;", 4)
        |> from([1])
      ])

    a = Activity.build(method(flow), e, 10)

    assert [
             ["initial" | _],
             ["internal", 4, nil, nil, [], [], [["Optional.map()"], [], _, []]],
             ["lambda", 4, "Warehouse/Reserve", nil, [], [], _],
             ["final" | _]
           ] = a["nodes"]

    assert a["edges"] == [[0, 1, nil], [1, 2, nil], [2, 3, nil]]
  end

  test "a call that makes a request is an action to its handler that splits the steps around it" do
    flow =
      straight([
        %{"kind" => "read", "class" => "com.x.Svc", "field" => "pricing", "line" => 2},
        call("java.lang.String#trim()Ljava/lang/String;", 2),
        call("com.g.PricingStub#getQuote(Lshop/Basket;)Lshop/Quote;", 2)
        |> Map.put("on", %{"field" => "pricing", "of" => %{"this" => true}}),
        call("java.lang.String#strip()Ljava/lang/String;", 3),
        call("org.web.Client#reserve()Lorg/web/Client$Spec;", 4),
        call("org.web.Client$Spec#send()V", 4)
      ])

    m =
      method(flow, %{
        "grpc" => %{
          "requests" => [
            %{"address" => "shop.v1.Pricing/GetQuote", "stub" => "com.g.PricingStub"}
          ]
        }
      })

    e = with_requests(m)
    a = Activity.build(m, e, 10)

    assert [
             ["initial" | _],
             ["internal", 2, nil, nil, [], [], [["String.trim()"] | _]],
             [
               "action",
               2,
               "Pricing/GetQuote → PricingEndpoint.getQuote(…)",
               26,
               # The stub's field goes to the call made on it.
               ["pricing : PricingStub"],
               [],
               [nil, effects]
             ],
             ["internal", 3, nil, nil, [], [], [["String.strip()"] | _]],
             # Two classes serve Reserve: a branch for each, the chain one call.
             ["decision", 4, "Warehouse/Reserve", nil, [], [], false],
             ["final" | _],
             ["action", 4, "Warehouse/Reserve → Store.reserve()", 27 | _],
             ["action", 4, "Warehouse/Reserve → Store.reserve()", 28 | _],
             ["merge" | _]
           ] = a["nodes"]

    # The call sends Basket (in, on its left) and receives Quote (out),
    # in place of its contract.
    assert [
             ["Basket", "grpc", "message", "in", 0 | _],
             ["Quote", "grpc", "message", "out", 0 | _]
           ] = effects

    # The frame shows the contract alone, no gRPC message.
    assert Enum.any?(a["effects"], &match?(["shop.v1.Pricing/GetQuote", "grpc", "call" | _], &1))
    refute Enum.any?(a["effects"], &match?([_, "grpc", "message" | _], &1))
  end

  test "a request that nothing in the map serves says so" do
    flow = straight([call("org.web.Client#reserve()V", 4)])
    m = method(flow)
    e = with_requests(m)

    links = [
      SdmapSdk.Link.new(
        "requests",
        m.id,
        e.by_id
        |> Map.values()
        |> Enum.find(&(&1.name == "shop.v1.Warehouse/Reserve"))
        |> Map.fetch!(:id),
        %{"lines" => [4], "heuristic" => true}
      )
    ]

    e = %{e | requests: SdmapUml.Requests.index(Map.values(e.by_id), links)}

    assert [
             _,
             ["action", 4, "Warehouse/Reserve → no provider in the map (heuristic)", nil | _],
             _
           ] =
             Activity.build(m, e, 10)["nodes"]
  end

  test "a request names the messages its contract carries: the request out, the response in" do
    op =
      Element.new("operation", "s", "grpc op",
        name: "pkg.Svc/Call",
        attributes: %{"contract" => %{"technology" => "grpc"}}
      )

    req = Element.new("data_type", "s", "grpc pkg.Req", name: "Req")
    rep = Element.new("data_type", "s", "grpc pkg.Rep", name: "Rep")
    by_id = Map.new([op, req, rep], &{&1.id, &1})

    links = [
      SdmapSdk.Link.new("requests", "m", op.id),
      SdmapSdk.Link.new("exposes", "server", op.id),
      SdmapSdk.Link.new("carries", op.id, req.id, %{"role" => "request"}),
      SdmapSdk.Link.new("carries", op.id, rep.id, %{"role" => "response"})
    ]

    effects = Activity.effects(links, by_id, %{})

    assert effects.all == {
             {"Rep", "grpc", "message", "in", "grpc pkg.Rep", rep.id},
             {"Req", "grpc", "message", "out", "grpc pkg.Req", req.id},
             {"pkg.Svc/Call", "grpc", "call", "out", nil, op.id}
           }

    # The method shows the contract alone; only its call shows the
    # messages. The side that offers the contract has no effects of it.
    assert effects.by_method == %{"m" => {0b100, 0b100}}
    assert effects.by_contract == %{op.id => 0b111}
  end

  test "messages of other technologies stay on the method that publishes" do
    queue =
      Element.new("channel", "s", "amqp q",
        name: "orders",
        attributes: %{"contract" => %{"technology" => "amqp"}}
      )

    msg = Element.new("data_type", "s", "java Order", name: "Order")
    by_id = Map.new([queue, msg], &{&1.id, &1})

    links = [
      SdmapSdk.Link.new("publishes", "m", queue.id),
      SdmapSdk.Link.new("carries", queue.id, msg.id)
    ]

    effects = Activity.effects(links, by_id, %{})

    assert {{"Order", "amqp", "message", "out", _, _}, {"orders", "amqp", _, "out", _, _}} =
             effects.all

    assert effects.by_method == %{"m" => {0b11, 0b11}}
  end

  test "a method that offers a contract has the messages it carries on its frame, the other way round" do
    op =
      Element.new("operation", "s", "grpc op",
        name: "pkg.Svc/Call",
        attributes: %{"contract" => %{"technology" => "grpc"}}
      )

    req = Element.new("data_type", "s", "grpc pkg.Req", name: "Req")
    rep = Element.new("data_type", "s", "grpc pkg.Rep", name: "Rep")
    serve = method(straight([call("java.util.Objects#hash()I", 1)]))
    by_id = Map.new([op, req, rep, serve], &{&1.id, &1})

    links = [
      SdmapSdk.Link.new("exposes", serve.id, op.id),
      SdmapSdk.Link.new("requests", "client", op.id),
      SdmapSdk.Link.new("carries", op.id, req.id, %{"role" => "request"}),
      SdmapSdk.Link.new("carries", op.id, rep.id, %{"role" => "response"})
    ]

    offered = Activity.offered(links, by_id)

    assert offered == %{
             serve.id => [
               {"Rep", "grpc", "message", "out", "grpc pkg.Rep", rep.id},
               {"Req", "grpc", "message", "in", "grpc pkg.Req", req.id}
             ]
           }

    e =
      env()
      |> Map.put(:offered, offered)
      |> Map.put(:effects, Activity.effects(links, by_id, %{}))

    a = Activity.build(serve, e, 10)

    assert a["messages"] == [
             ["Rep", "grpc", "message", "out", 0, "grpc pkg.Rep"],
             ["Req", "grpc", "message", "in", 0, "grpc pkg.Req"]
           ]

    # Offering leaves nothing: no effects of the method's own, and it opens.
    refute Map.has_key?(a, "effects")
    refute Map.has_key?(Activity.build(serve, env(), 10), "messages")
  end

  # A class Util that is no bean, in file "c-util", with norm() calling
  # deep(), which sends to Kafka and calls the behaviour run() of bean Svc.
  defp with_util(e) do
    util = Element.new("unit", "s", "com.x.Util", name: "Util")

    channel =
      Element.new("channel", "s", "orders",
        name: "orders",
        attributes: %{"contract" => %{"technology" => "kafka"}}
      )

    norm =
      Element.new("function", "s", "com.x.Util#norm()V",
        name: "norm()",
        parent: util.id,
        attributes: %{"control_flow" => straight([call("com.x.Util#deep()V", 21)])}
      )

    deep =
      Element.new("function", "s", "com.x.Util#deep()V",
        name: "deep()",
        parent: util.id,
        attributes: %{
          "control_flow" =>
            straight([call("org.lib.Kafka#send()V", 31), call("com.x.Svc#run()V", 32)])
        }
      )

    send = Element.new("function", "s", "org.lib.Kafka#send()V", name: "send()")
    added = [util, channel, norm, deep]
    by_id = Map.merge(e.by_id, Map.new(added, &{&1.id, &1}))

    links = [
      SdmapSdk.Link.new("calls", norm.id, deep.id),
      SdmapSdk.Link.new("calls", deep.id, e.by_key["com.x.Svc#run()V"].id),
      SdmapSdk.Link.new("publishes", deep.id, channel.id)
    ]

    e =
      %{
        e
        | by_key: Map.merge(e.by_key, %{util.key => util, norm.key => norm, deep.key => deep}),
          by_id: by_id
      }
      |> Map.put(:classes, %{util.id => "c-util"})
      |> Map.put(:effects, Activity.effects(links, by_id, %{}))

    {e, norm, deep, send}
  end

  test "calls into classes that are no beans open from the class's own file, down to the code" do
    {e, norm, deep, _send} = with_util(env())
    flow = straight([call("com.x.Util#norm()V", 1)])
    run = %{e.by_key["com.x.Svc#run()V"] | attributes: %{"control_flow" => flow}}

    # The bean's file keeps its own activities; norm() is in Util's file.
    {all, outside} = Activity.bean([run], e, 10)
    assert Map.keys(all) == ["5"]
    assert outside == [norm]
    norm_key = Activity.key(norm, e)
    deep_key = Activity.key(deep, e)

    # The step names its activity in Util's file, and the effect it
    # reaches further in.
    kafka = ["orders", "kafka", "channel", "out", 1]

    assert [
             _,
             [
               "internal",
               1,
               _,
               _,
               _,
               _,
               [_, _, [["Util.norm()", ["c-util", ^norm_key], [^kafka]]], [^kafka]]
             ],
             _
           ] = all["5"]["nodes"]

    # Util's file holds norm() and deep(), which it reaches; deep() leaves
    # by Kafka itself, so norm() names that as deep() does: no activity to
    # open, but its own effect.
    files = Activity.classes(outside, e)
    assert Map.keys(files) == ["c-util"]
    assert Map.keys(files["c-util"]) |> Enum.sort() == Enum.sort([norm_key])

    assert [
             _,
             ["internal", 21, _, _, _, _, [_, _, [["Util.deep()", nil, [direct]]], [direct]]],
             _
           ] = files["c-util"][norm_key]["nodes"]

    assert direct == ["orders", "kafka", "channel", "out", 0]
    refute Map.has_key?(files["c-util"], deep_key)
  end

  test "code of a class that is no bean calls back into beans" do
    {e, norm, deep, _send} = with_util(env())
    # Without its own effect, deep() opens, and its call of run() is an
    # action of bean Svc again.
    e = Map.put(e, :effects, Activity.effects([], e.by_id, %{}))
    files = Activity.classes([norm], e)
    deep_key = Activity.key(deep, e)
    assert Map.has_key?(files["c-util"], deep_key)

    assert Enum.any?(
             files["c-util"][deep_key]["nodes"],
             &match?(["action", 32, "SvcBean.run()", 5, _, _, _], &1)
           )
  end

  test "a file trigger starts a method, and a folder is drawn as a folder" do
    file = fn type, concept, path, extra ->
      Element.new(type, "s", "file - " <> path,
        name: path,
        attributes: %{
          "contract" => SdmapSpec.Contract.attribute(concept, "file", nil, path),
          "file" => Map.merge(%{"path" => path}, extra)
        }
      )
    end

    arrive = file.("trigger", "trigger", "/in/", %{"patterns" => ["*.xml", "{}.csv"]})
    folder = file.("dataset", "data", "/out/", %{"patterns" => ["{}.xml"]})
    sheet = file.("dataset", "data", "/etc/rates.csv", %{})
    by_id = Map.new([arrive, folder, sheet], &{&1.id, &1})

    links = [
      SdmapSdk.Link.new("handles", "m0", arrive.id),
      SdmapSdk.Link.new("writes", "m0", folder.id),
      SdmapSdk.Link.new("reads", "m0", sheet.id)
    ]

    assert Activity.offered(links, by_id) == %{
             "m0" => [{"/in/ *.xml, {}.csv", "file", "trigger", "in", nil, arrive.id}]
           }

    %{all: all} = Activity.effects(links, by_id, %{})

    assert Enum.sort(Tuple.to_list(all)) == [
             {"/etc/rates.csv", "file", "file", "in", nil, sheet.id},
             {"/out/ {}.xml", "file", "folder", "out", nil, folder.id}
           ]
  end

  test "a call in a method behind an entry has the effects it has for that entry" do
    method = &Element.new("function", "s", "x.Shop##{&1}()V", name: &1 <> "()", attributes: &2)
    flow = %{"control_flow" => straight([call("x.Shop#send()V", 1)])}
    send = method.("send", %{})
    [pdf, csv] = for n <- ~w(pdf csv), do: method.(n, %{})
    [invoice, orders] = for n <- ~w(invoice orders), do: method.(n, flow)

    [invoice_pdf, orders_csv] =
      files =
      for n <- ~w(invoice.pdf orders.csv) do
        contract = %{"technology" => "file", "address" => n}
        Element.new("dataset", "s", "file #{n}", name: n, attributes: %{"contract" => contract})
      end

    get = Element.new("operation", "s", "http GET /", name: "GET /")
    methods = [send, pdf, csv, invoice, orders]
    by_id = Map.new([get | methods] ++ files, &{&1.id, &1})
    only = fn m, to -> %{attributes: %{"calls" => %{send.id => [to.id]}}, from: m.id} end

    links =
      [
        SdmapSdk.Link.new("calls", invoice.id, send.id),
        SdmapSdk.Link.new("calls", orders.id, send.id),
        SdmapSdk.Link.new("calls", send.id, pdf.id),
        SdmapSdk.Link.new("calls", send.id, csv.id),
        SdmapSdk.Link.new("writes", pdf.id, invoice_pdf.id),
        SdmapSdk.Link.new("writes", csv.id, orders_csv.id)
      ] ++
        for %{from: from, attributes: a} <- [only.(invoice, pdf), only.(orders, csv)],
            do: SdmapSdk.Link.new("exposes", from, get.id, a)

    effects = Activity.effects(links, by_id, %{})
    # The method that both share has the effects of either.
    assert effects.by_method[send.id] == {0, 3}
    assert effects.entered[invoice.id][send.id] == 1
    assert effects.entered[orders.id][send.id] == 2

    # Also where something intercepts what the shared method calls.
    round = &if(&1 == send.id, do: [&2])
    effects = Activity.effects(links, by_id, %{}, %{}, round)
    assert effects.entered[invoice.id][send.id] == 1
    assert effects.entered[orders.id][send.id] == 2

    e =
      Map.merge(env(), %{by_id: by_id, by_key: Map.new(methods, &{&1.key, &1}), effects: effects})

    {all, _} = Activity.bean([invoice], e, 10)
    shown = inspect(all, limit: :infinity)
    assert shown =~ "invoice.pdf"
    refute shown =~ "orders.csv"
  end

  test "effects reach through calls, cycles and dispatch, each component once" do
    ids = for i <- 0..5, do: "m#{i}"
    [m0, m1, m2, m3, m4, m5] = ids

    t =
      Element.new("dataset", "s", "t",
        name: "t",
        attributes: %{"contract" => %{"technology" => "sql"}, "shape" => "table"}
      )

    impl = Element.new("function", "s", "Impl#x()V", name: "x()")
    by_id = %{t.id => t, impl.id => impl}

    links = [
      # m0 -> m1 <-> m2 -> m3 (writes t); m4 alone; m5 calls m4.
      SdmapSdk.Link.new("calls", m0, m1),
      SdmapSdk.Link.new("calls", m1, m2),
      SdmapSdk.Link.new("calls", m2, m1),
      SdmapSdk.Link.new("calls", m2, m3),
      SdmapSdk.Link.new("writes", m3, t.id),
      SdmapSdk.Link.new("calls", m5, m4),
      # m4 calls an interface method that Impl#x() implements, which reads t.
      SdmapSdk.Link.new("calls", m4, "iface", %{"dispatch" => true}),
      SdmapSdk.Link.new("reads", impl.id, t.id)
    ]

    effects = Activity.effects(links, by_id, %{"iface" => [impl]})

    assert effects.all ==
             {{"t", "sql", "table", "in", "table:" <> t.id, t.id},
              {"t", "sql", "table", "out", "table:" <> t.id, t.id}}

    assert effects.by_method == %{
             m0 => {0, 0b10},
             m1 => {0, 0b10},
             m2 => {0, 0b10},
             m3 => {0b10, 0b10},
             m4 => {0, 0b01},
             m5 => {0, 0b01},
             impl.id => {0b01, 0b01}
           }
  end

  test "effects behind a dispatched call are those of the methods its places reach" do
    table = fn name ->
      Element.new("dataset", "s", name,
        name: name,
        attributes: %{"contract" => %{"technology" => "sql"}, "shape" => "table"}
      )
    end

    [a, b, p] = Enum.map(~w(a b p), table)
    code = %{"control_flow" => %{"nodes" => []}}
    impl_a = Element.new("function", "s", "A#x()V", name: "x()", attributes: code)
    impl_b = Element.new("function", "s", "B#x()V", name: "x()", attributes: code)
    iface = Element.new("function", "s", "I#x()V", name: "x()")
    by_id = Map.new([a, b, p, impl_a, impl_b, iface], &{&1.id, &1})

    links = [
      SdmapSdk.Link.new("calls", "m", iface.id, %{"dispatch" => true}),
      SdmapSdk.Link.new("writes", impl_a.id, a.id),
      SdmapSdk.Link.new("writes", impl_b.id, b.id),
      # What the map says about the interface method holds for every class.
      SdmapSdk.Link.new("reads", iface.id, p.id)
    ]

    implementations = %{iface.id => [impl_a, impl_b]}

    names = fn effects ->
      {_direct, all} = effects.by_method["m"]

      for {e, i} <- Enum.with_index(Tuple.to_list(effects.all)),
          Bitwise.band(all, Bitwise.bsl(1, i)) != 0,
          do: elem(e, 0)
    end

    assert names.(Activity.effects(links, by_id, implementations)) == ["a", "b", "p"]

    reached = %{{"m", iface.id} => [impl_a.id]}
    assert names.(Activity.effects(links, by_id, implementations, reached)) == ["a", "p"]
  end

  property "the effects do not depend on the order of the links" do
    links =
      for {f, t} <- [{"a", "b"}, {"b", "c"}, {"c", "a"}, {"c", "d"}, {"e", "d"}],
          do: SdmapSdk.Link.new("calls", f, t)

    links =
      links ++ [SdmapSdk.Link.new("requests", "d", "op"), SdmapSdk.Link.new("reads", "a", "ds")]

    by_id = %{
      "op" => Element.new("operation", "s", "op", name: "GET /x"),
      "ds" => Element.new("dataset", "s", "ds", name: "x")
    }

    expected = Activity.effects(links, by_id, %{})

    check all(order <- StreamData.list_of(StreamData.integer(), length: length(links))) do
      shuffled = links |> Enum.zip(order) |> Enum.sort_by(&elem(&1, 1)) |> Enum.map(&elem(&1, 0))
      assert Activity.effects(shuffled, by_id, %{}) == expected
    end
  end

  property "the activity depends on the flow alone, not on the order of its edges" do
    check all(order <- StreamData.list_of(StreamData.integer(), length: 9)) do
      flow =
        straight([
          call("com.x.Repo#save()V", 1),
          call("java.util.List#add(Ljava/lang/Object;)Z", 2),
          %{"kind" => "read", "class" => "com.x.Svc", "field" => "count", "line" => 3},
          call("com.x.Svc#run()V", 4)
        ])

      shuffled =
        Map.update!(flow, "edges", fn edges ->
          edges |> Enum.zip(order) |> Enum.sort_by(&elem(&1, 1)) |> Enum.map(&elem(&1, 0))
        end)

      assert Activity.build(method(shuffled), env(), 10) ==
               Activity.build(method(flow), env(), 10)
    end
  end
end
