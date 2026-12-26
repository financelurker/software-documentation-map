# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaArchive.ObjectsTest do
  use ExUnit.Case, async: true

  alias SdmapJavaArchive.Objects

  @future "java.util.concurrent.CompletableFuture"
  @to "Ljava/util/function/"
  @combine "#{@future}#thenCombine(Ljava/util/concurrent/CompletionStage;#{@to}BiFunction;)L#{@future};"
  @lambda %{"kind" => "call", "lambda" => true, "method" => "a.Run#lambda$0(La/P;La/P;)La/P;"}

  # What the lambda at node 0 receives in a method with these nodes, where
  # its code returns `value`.
  defp receives(nodes, value \\ nil) do
    method = fn name, descriptor, nodes ->
      flow = %{"nodes" => nodes, "edges" => [], "truncated" => false}
      %{name: name, descriptor: descriptor, access: ["static"], control_flow: flow}
    end

    returned = [%{"kind" => "return", "value" => value}]
    run = method.("run", "()V", [@lambda | nodes])
    code = method.("lambda$0", "(La/P;La/P;)La/P;", returned)
    classes = for name <- ~w(a.A a.B), do: %{name: name, fields: [], methods: []}

    [run | _] =
      hd(Objects.mark([%{name: "a.Run", fields: [], methods: [run, code]} | classes])).methods

    hd(run.control_flow["nodes"])["receives"]
  end

  defp call(method, on, from),
    do: %{"kind" => "call", "method" => method, "on" => on, "from" => from}

  defp made(class), do: %{"kind" => "create", "class" => class, "method" => class <> "#<init>()V"}
  defp at(i), do: %{"node" => i}
  defp parameter(i), do: %{"parameter" => i}

  test "each parameter gets what the method of the JDK gives it" do
    assert receives([call(@combine, parameter(0), [parameter(1), at(0)])]) ==
             [parameter(0), parameter(1)]

    for_each = "java.util.Map#forEach(#{@to}BiConsumer;)V"
    assert receives([call(for_each, parameter(0), [at(0)])]) == [nil, parameter(0)]

    failed = "#{@future}#exceptionally(#{@to}Function;)L#{@future};"
    assert receives([call(failed, parameter(0), [at(0)])]) == [nil]
  end

  test "a collection that the method fills gives the objects in it" do
    add = "java.util.List#add(Ljava/lang/Object;)Z"
    sort = "java.util.List#sort(Ljava/util/Comparator;)V"

    nodes = [
      made("java.util.ArrayList"),
      made("a.A"),
      call(add, at(1), [at(2)]),
      made("a.B"),
      call(add, at(1), [at(4)]),
      call(sort, at(1), [at(0)])
    ]

    both = %{"one_of" => [at(2), at(4)]}
    assert receives(nodes) == [both, both]
  end

  # What the last node of `run` holds, by class, next to the other methods.
  defp holds(nodes, others \\ []),
    do: nodes |> marked(others) |> Map.fetch!("run") |> held(length(nodes) - 1)

  # The nodes of the methods, by name.
  defp marked(nodes, others) do
    methods =
      for {name, descriptor, nodes} <- [{"run", "()V", nodes} | others] do
        access = if name == "open", do: ["public"], else: ["private", "static"]
        flow = %{"nodes" => nodes, "edges" => [], "truncated" => false}
        %{name: name, descriptor: descriptor, access: access, control_flow: flow}
      end

    others = for name <- ~w(a.A a.B), do: %{name: name, fields: [], methods: []}
    [run | _] = Objects.mark([%{name: "a.Run", fields: [], methods: methods} | others])
    Map.new(run.methods, &{&1.name, &1.control_flow["nodes"]})
  end

  defp held(nodes, i) do
    with [_ | _] = values <- Enum.at(nodes, i)["objects"],
         do: for(v <- values, do: v["class"] || Enum.at(nodes, v["node"])["class"])
  end

  @queue "java.util.concurrent.LinkedBlockingQueue"
  @put "java.util.concurrent.BlockingQueue#put(Ljava/lang/Object;)V"
  @take "java.util.concurrent.BlockingQueue#take()Ljava/lang/Object;"

  test "what a queue holds that other methods and lambdas fill" do
    fill = &[made("a.A"), call(@put, parameter(&1), [at(0)])]
    helper = "a.Run#fill(Ljava/util/Queue;)V"

    taken = [made(@queue), call(helper, nil, [at(0)]), call(@take, at(0), [])]
    assert holds(taken, [{"fill", "(Ljava/util/Queue;)V", fill.(0)}]) == ["a.A"]
    # Code that is not known may put anything there.
    assert holds([
             made(@queue),
             call("b.Lib#fill(Ljava/util/Queue;)V", nil, [at(0)]),
             call(@take, at(0), [])
           ]) == nil

    lambda = %{"kind" => "call", "lambda" => true, "method" => helper, "from" => [at(0)]}

    start =
      call("java.util.concurrent.Executor#execute(Ljava/lang/Runnable;)V", parameter(0), [at(1)])

    taken = [made(@queue), lambda, start, call(@take, at(0), [])]
    assert holds(taken, [{"fill", "(Ljava/util/Queue;)V", fill.(0)}]) == ["a.A"]
  end

  test "what a container holds that a method returns" do
    make = fn name ->
      {name, "()Ljava/util/Queue;", [made(@queue), %{"kind" => "return", "value" => at(0)}]}
    end

    taken =
      &[
        call("a.Run##{&1}()Ljava/util/Queue;", nil, []),
        made("a.B"),
        call(@put, at(0), [at(1)]),
        call(@take, at(0), [])
      ]

    others = [make.("make"), make.("open")]
    assert taken.("make") |> marked(others) |> Map.fetch!("make") |> held(0) == ["a.B"]
    # Other code may get the queue of a public method.
    assert taken.("open") |> marked(others) |> Map.fetch!("open") |> held(0) == nil
  end

  test "a method reference completes the future, also through what gives it back" do
    complete = "#{@future}#complete(Ljava/lang/Object;)Z"

    reference = fn on ->
      %{"kind" => "call", "lambda" => true, "method" => complete, "on" => on}
    end

    done = "#{@future}#completedFuture(Ljava/lang/Object;)L#{@future};"
    accept = "#{@future}#thenAccept(#{@to}Consumer;)L#{@future};"
    join = "#{@future}#join()Ljava/lang/Object;"
    timeout = "#{@future}#orTimeout(JLjava/util/concurrent/TimeUnit;)L#{@future};"

    first = [made(@future), made("a.A"), call(done, nil, [at(1)])]

    assert holds(
             first ++ [reference.(at(0)), call(accept, at(2), [at(3)]), call(join, at(0), [])]
           ) == ["a.A"]

    checked =
      call("java.util.Objects#requireNonNull(Ljava/lang/Object;)Ljava/lang/Object;", nil, [at(0)])

    nodes = first ++ [checked, reference.(at(3)), call(accept, at(2), [at(4)])]

    assert holds(
             nodes ++ [call(timeout, at(0), [%{"constant" => 1}, nil]), call(join, at(6), [])]
           ) == ["a.A"]
  end

  test "a copy whose constructor the node does not name is not empty" do
    add = "java.util.List#add(Ljava/lang/Object;)Z"
    get = "java.util.List#get(I)Ljava/lang/Object;"

    filled = fn from ->
      copy = %{
        "kind" => "create",
        "class" => "java.util.ArrayList",
        "from" => [%{"one_of" => from}]
      }

      holds([
        copy,
        made("a.A"),
        call(add, at(0), [at(1)]),
        call(get, at(0), [%{"constant" => 0}])
      ])
    end

    assert filled.([%{"constant" => 10}, %{"constant" => 20}]) == ["a.A"]
    assert filled.([parameter(0), parameter(1)]) == nil
  end

  test "the work grows with the size of a method, not with its square" do
    list = fn i ->
      [
        made("java.util.ArrayList"),
        made("a.A"),
        call("java.util.List#add(Ljava/lang/Object;)Z", at(4 * i), [at(4 * i + 1)]),
        call(
          "java.util.concurrent.CompletableFuture#toCompletableFuture()L#{@future};",
          at(max(4 * i - 1, 0)),
          []
        )
      ]
    end

    work = fn n ->
      nodes = Enum.flat_map(0..(n - 1), list)
      {:reductions, before} = Process.info(self(), :reductions)
      holds(nodes)
      {:reductions, later} = Process.info(self(), :reductions)
      later - before
    end

    work.(10)
    assert work.(400) < 3 * work.(200)
  end

  test "a future that nothing completes gives nothing" do
    either =
      "#{@future}#applyToEither(Ljava/util/concurrent/CompletionStage;#{@to}Function;)L#{@future};"

    assert receives([made(@future), call(either, parameter(0), [at(1), at(0)])]) ==
             [parameter(0)]

    assert receives([made(@future), made(@future), call(either, at(1), [at(2), at(0)])]) ==
             [nil]
  end

  test "reduce gives the start, or what the function returned before" do
    reduce =
      "java.util.stream.Stream#reduce(Ljava/lang/Object;#{@to}BinaryOperator;)Ljava/lang/Object;"

    nodes = [made("a.A"), call(reduce, parameter(0), [at(1), at(0)])]

    assert receives(nodes, parameter(0)) == [at(1), parameter(0)]
    # It returns an element, or something that is not known.
    either = %{"one_of" => [at(1), parameter(0)]}
    assert receives(nodes, parameter(1)) == [either, parameter(0)]
    assert receives(nodes, nil) == [nil, parameter(0)]
  end

  test "nothing is said of a lambda that another call gets too, or that no known method gets" do
    combine = call(@combine, parameter(0), [parameter(1), at(0)])
    other = call("b.Lib#take(#{@to}BiFunction;)V", nil, [at(0)])

    assert receives([combine, other]) == [nil, nil]
    assert receives([other]) == nil
  end
end
