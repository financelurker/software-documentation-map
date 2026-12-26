# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapWebmap.Activity do
  import Bitwise

  @moduledoc """
  The activity of a bean's behaviour, as the page draws it: the method's
  `control_flow` (see the specification's data model) brought to the terms
  of the map.

    * A call of another bean's method, or of a behaviour of the bean, is an
      `action`: a call behaviour action that the page can jump from.
    * Calls of the bean's own helpers, of classes that are no beans, of
      libraries and of the JDK are folded into `internal` steps: a chain of
      them without a branch is one step. A step names what it calls and the
      beans and resources that the helpers among them reach, and lists its
      calls in order, each with where its activity is if it opens (see
      below).
    * A read or write of a field of an instance, also through a plain getter
      or setter, is data flow: an object node that is an input of the
      action after it (a read) or an output of the action before it (a
      write). Where there is no such action, it stays an `object` node.
    * A call that may be dispatched (`dispatch: true`, see the
      specification) to an extension point, an abstract method or one that
      other methods override, is a `decision` on the call, with one branch
      per method with code that it may reach (see
      `SdmapReach.Dispatch.implementations/2`), guarded by the simple name of
      its class, each a call of that method as above, joined by a `merge`.
      Where it may reach only one method, the call is a call of that
      method, with no decision. The branch of a lambda that implements
      the method (see the `implements` links with `lambda: true`) is a
      `lambda` action, labelled with its class and line (see
      `SdmapUml.Sequence.alternative/2`), also if it is the only one. An
      abstract method that nothing in the map implements (such as a
      query method of a Spring Data repository, whose code the framework
      makes at run time) is a call like any other: an action with its
      effects, or a step where the map ends with `no code`.
    * A call in Erlang or Elixir on a module known only at run time
      (`dynamic`) is the call of the callback that the analyzer pairs it
      with by name, which adds "(heuristic)", or `?.run/1()` if none.
    * A call that only prepares a message (a call of its builder, see
      `SdmapUml.Prepare`, with the classes in `builders`) is an internal
      step that joins the chain of internal steps around it as any other;
      a step with such calls is a `prepare` step instead, labelled
      "Prepare <message>", with what it results in (the message, or its
      builder if no call builds it) as outputs.
    * Where the control flow creates an object (a step `creation` of the
      specification: a builder, setters on a new object, a copy), the
      nodes that do it are one `creation` node "Create <type>", with the type as its output and its
      parts: a step per attribute with its value and the calls that
      compute it (each as the node it is anywhere else, a plain getter
      too), calls that feed several steps, and conditions.
    * A call that makes a request or publishes (see `SdmapUml.Requests`)
      is an action of its own, never part of an internal or prepare step:
      "contract → handler" (a gRPC method without its package), which
      targets the handler's method, so that it opens there, with the
      contracts and the messages they carry as effects; a gRPC call
      shows only its messages, not its contract. Where several
      methods may handle it, it is a decision with a branch for each;
      where the map has none, the action says "no provider in the map".
      A call of its fluent chain is part of it, and a field read on the
      same line whose type is the class of the call (the stub, the
      `RestTemplate`) is its input. Links found by a heuristic add
      "(heuristic)".
    * The messages of an action's or lambda's effects are drawn from the
      call's side: what it sends goes in, what it receives comes out. The
      activity's own effects and `messages` keep the method's side.
    * gRPC messages show only at a gRPC call's own action and in the
      activity of the handler that offers the contract (`messages`).
      Every other node and the activity's own effects show the contract
      alone.
    * A `return` is an end of its own (`return`), with the value it
      returns as its text where the data flow proves it (see
      `return_text/3`); its path ends there, and the final node goes
      when no path reaches it. An `update` (a branch that only changes
      local variables) is a step that names them.
    * A lambda is a `lambda` action, with the key of its body's activity
      if that is a method of the bean. A lambda body always has its
      activity, also when it leaves the application by a contract (the
      node then also names the contracts). A method reference
      (`this::check`, `repo::save`, `String::trim`) is no lambda body: it
      stands for a call of the method it names, so it is a node like
      that call, also where it is handed to a call or a pipeline; a
      dispatched one that reaches several methods names them and what
      they cause together.
    * A constructor of the application whose code causes something is a
      call that opens it.
    * Behind a call that hands an object to code outside the map (its
      node names the methods as `handed`) stands a step for each of
      them, `Task::run (possible)`, that opens the method.
    * Where advice goes on to what it intercepts (a step `proceed`), the
      call names the method that runs there, or how many may, with a step
      for each of the first that opens it.
    * The effects of a call that something intercepts are those of the
      method and of the code that intercepts it; where the call is an
      action, that code has steps of its own in its frame for them (see
      `aspects` below). Those of an activity include, as deeper ones,
      those of the code round it.

  A call opens, down to the code, wherever the method it calls has a
  control flow and is no boundary: a helper (a method of the bean's class
  that is no behaviour) from the bean's own file, a method of a class that
  no bean represents from that class's file (see `class_file/2`), a method
  of another bean from that bean's file (`files`), which also holds the
  methods of the bean that are no behaviours but that code outside the
  bean calls.
  `bean/3` adds the activities of the helpers that the behaviours reach,
  under their keys (see `key/2`), and names the methods of such classes
  they reach; `classes/2` makes the files of those classes, with what they
  reach in turn. So code of a class that is no bean opens, and its calls
  of beans are actions again, as in a bean's activity.

  A method through which the application leaves itself by a contract and
  that calls no further code of the application (`calling`) is a
  boundary: it has effects of its own (see `effects/3`) and no activity
  to open. One that calls further code opens like any other; its own
  effects stay on its node. A node that calls something names its effects: those of the
  method it calls itself, and those that method reaches further in.

  Names of classes that the output hides (see `root/1`) stay out: such a
  call or creation is an internal step named "…", such a field no node.

  Where a call of code of the application (a class in one of the map's
  own packages) opens nothing and is no boundary, the map ends there, and
  the call says why: `unresolved` (the method's code is not in the map,
  such as one declared in a library type, also where the map has it as
  inherited, attribute `inherited`), `no code` (it has no control flow,
  such as an abstract or native method) or `not opened` (the page has no
  activity for it). So does a lambda whose body does not open, and the
  branch of a dispatched call that nothing in the map implements. Calls
  of libraries and the JDK end the map as expected and say nothing, but
  for a call by reflection (`Method.invoke`), which runs a method that
  the map cannot tell: `reflection`.

  The result is a JSON-compatible map:

    * `nodes`: `[kind, line, text, target, inputs, outputs, extra]` each,
      where `kind` is `initial`, `final`, `return`, `update`, `merge`,
      `decision`, `throw`, `receive`, `send`,
      `action`, `lambda`, `create`, `internal`, `prepare` or `object`;
      `line` the source line or `nil`; `text` the condition of a decision
      (`nil` if computed), the value a `return` returns (`nil` if not
      known), the variables of an `update`, the error a `throw` raises
      where the compiler adds it (`nil` otherwise), the label of an action,
      `create`, `prepare` or
      `object`; `target` the element number of an action's method;
      `inputs` and `outputs` the object nodes of the node; `extra` for an
      `internal` or `prepare` step `[calls, reaches, steps, effects]` (for
      a `prepare` step, `calls` names only those that prepare no message)
      with `steps` its calls in order as `[label, ref, effects]`, with
      why the map ends there as a fourth field if it does, and
      `effects` those of all of them, for
      an `action` `[file, effects]` with the file (`uml/f/<file>.js`) that
      holds the activity of its method or `nil`, for a `lambda`
      `[ref, effects]`, with why the map ends there as a third field if
      it does, for a decision whether its condition is computed,
      for an `object` node `"in"` or `"out"`, otherwise `nil`; a `ref`
      names the activity a call opens: its key in the same file, `[file,
      key]` in the file of a class (`uml/c/…`), or `nil`; `effects` are
      `[name, technology, shape, direction, deep]` each (see `effect()`),
      with the key of the message's structure as a sixth field if the map
      knows it (see `SdmapWebmap.Uml.structure_json/4`), `deep` 1 for those further in, the direct ones first, then each
      sorted; at most six, then the number of all if there are more. A
      table that a query only joins counts as a join of the effect of its
      root's table where that is among them: that effect has the number of
      tables it joins as an eighth field (after the element's number, or
      `nil`)
    * `edges`: `[from, to, guard]`, sorted
    * `regions`: `[nodes, handler, exception]`: the protected nodes, the
      node where the handler starts and the simple names of the exceptions
      caught there, sorted and joined by ` | ` (`any` for a `finally`); one
      region for each handler and set of nodes
    * `params`: the simple names of the parameter types
    * `result`: the simple name of the return type, `nil` for `void`
    * `truncated`: whether the analysis cut the method's flow
    * `effects`: the effects of the method's own code (as above), if any
    * `aspects`: the frames of cross-cutting behaviour, if any (see
      `SdmapWebmap.Activity.Aspects`): `own` around the whole activity, and
      `nodes` as `[node, frames]` around calls, each list outermost first.
      A frame whose code has effects ends with two lists more: the numbers
      of the nodes that stand in it before and after the call, "before
      proceed()" and "after proceed()", each an `action` that opens the
      code. No edge names them; the call has the effects of the method
      alone
    * `messages`: the messages that the contracts the method offers
      (`exposes` or `listens` on) carry, as effects (see `offered/2`), if
      any: the request coming in, the response going out
  """

  alias SdmapWebmap.Activity.{Aspects, Closure, Pipeline}

  @type env :: %{
          optional(:files) => %{String.t() => String.t()},
          optional(:effects) => effects(),
          optional(:classes) => %{String.t() => String.t()},
          optional(:in_classes) => boolean(),
          optional(:implementations) => %{String.t() => [SdmapSdk.Element.t()]},
          optional(:dispatch) => SdmapReach.Dispatch.t(),
          optional(:caller) => SdmapSdk.Element.t(),
          optional(:variants) => %{String.t() => [SdmapSdk.Element.t()]},
          optional(:this) => SdmapSdk.Element.t(),
          optional(:calling) => MapSet.t(String.t()),
          optional(:handed) => MapSet.t({String.t(), String.t()}),
          optional(:builders) => SdmapUml.Prepare.builders(),
          optional(:offered) => %{String.t() => [effect()]},
          optional(:aspects) => Aspects.t(),
          optional(:requests) => SdmapUml.Requests.t(),
          optional(:anonymous) => %{String.t() => [SdmapSdk.Element.t()]},
          by_key: %{String.t() => SdmapSdk.Element.t()},
          by_id: %{String.t() => SdmapSdk.Element.t()},
          numbers: %{String.t() => non_neg_integer()},
          ids: %{non_neg_integer() => String.t()},
          beans: %{non_neg_integer() => non_neg_integer()},
          behaviours: MapSet.t(String.t()),
          roots: MapSet.t(String.t()),
          calls: %{String.t() => list()},
          links: %{non_neg_integer() => list()}
        }

  @typedoc """
  An effect outside the application: the contract's name (or that of a
  message it carries), its technology (or `nil`), the shape that draws it
  (`table`, `records`, `file`, `folder`, `call`, `channel`, `message` or
  `other`), whether the code takes from it (`in`) or gives to it
  (`out`), for a message whose structure the map knows, the key of
  its `data_type` element, else `nil`, and the id of the element (`nil`
  for one the output does not show).
  """
  @type effect ::
          {String.t(), String.t() | nil, String.t(), String.t(), String.t() | nil,
           String.t() | nil}

  @typedoc """
  A table that a query reaches only through joins (a `reads` link with
  `via` and without `named`): its effect and the tables of the root
  entities of the joins, sorted.
  """
  @type joined :: {:joined, effect(), [String.t()]}

  @typedoc """
  The effects of the methods (see `effects/3`): all effects, sorted, as
  a tuple, and for each method with any, its direct ones and all it
  reaches as bit sets over that tuple, and for each contract that code
  requests or publishes to, the bit set of its effect and the messages it
  carries (`by_contract`). `joined` is the bit set of the
  joined tables (see `t:joined/0`), `roots` the bits of the effects of
  each one's root tables, in order. `entered` holds, for each method that
  runs for entries alone whose links name what they call, what each method
  behind it reaches for them, as a bit set. `elsewhere` is, for each application
  that shares code with others, the bit set of the effects that a chain
  in it does not have (see `effects/4`).
  """
  @type effects :: %{
          all: tuple(),
          by_method: %{String.t() => {non_neg_integer(), pos_integer()}},
          by_contract: %{String.t() => pos_integer()},
          entered: %{String.t() => %{String.t() => non_neg_integer()}},
          elsewhere: %{String.t() => pos_integer()},
          joined: non_neg_integer(),
          roots: %{non_neg_integer() => [pos_integer()]}
        }

  # How deep the helpers of a bean are followed for what an internal step
  # reaches, as for the flows of its behaviours (FLOW_INLINE_DEPTH).
  @reach_depth 4
  # What stands for the name of something that the output hides.
  @hidden "…"

  # At most this many names of what an internal step calls and reaches.
  @max_names 8
  # At most this many effects of a call, then their number.
  @max_effects 6
  # The number of bits set in each byte.
  @bits List.to_tuple(for b <- 0..255, do: Enum.sum(for <<(x::1 <- <<b>>)>>, do: x))
  # Elements a helper reaches by a link: those of the map's areas.
  @resource_types ~w(operation config_property config_source dataset template trigger resource_file)

  @doc """
  The activity of `method`, a behaviour of the bean with element number
  `own` (or `nil`), or `nil` if the method has no control flow.
  """
  @spec build(SdmapSdk.Element.t(), env(), non_neg_integer() | nil) :: map() | nil
  def build(method, env, own) do
    case with_helpers(method, env, own) do
      {activity, _helpers} -> activity
      nil -> nil
    end
  end

  @doc """
  The activities of the behaviours `methods` of the bean with element
  number `own` and of the helpers they reach, directly or through other
  helpers, by `key/2`.
  """
  @spec bean([SdmapSdk.Element.t()], env(), non_neg_integer() | nil) ::
          {%{String.t() => map()}, [SdmapSdk.Element.t()]}
  def bean(methods, env, own) do
    {acc, outside} = reach(methods, env, own, {%{}, []}, %{}, in_turn(env))
    {acc, outside |> Enum.uniq_by(& &1.id) |> Enum.sort_by(& &1.id)}
  end

  @typedoc """
  Maps a function over a list, in order, calling it with each item and
  the `env` that `classes/3` got (or the same term, read from elsewhere).
  """
  @type mapper :: ([SdmapSdk.Element.t()], (SdmapSdk.Element.t(), env() -> term()) -> [term()])

  @doc "`classes/3`, building one method after another."
  @spec classes([SdmapSdk.Element.t()], env()) :: %{String.t() => %{String.t() => map()}}
  def classes(methods, env), do: classes(methods, env, in_turn(env))

  @doc """
  The activities of the methods `methods` of classes that are no beans
  (see `class_file/2`) and of those that they reach in such classes,
  directly or through others: by the file of each class, by `key/2`.
  The methods found in each round are built by `map`, which may spread
  them over schedulers.
  """
  @spec classes([SdmapSdk.Element.t()], env(), mapper()) ::
          %{String.t() => %{String.t() => map()}}
  def classes(methods, env, map) do
    {acc, []} = reach(methods, Map.put(env, :in_classes, true), nil, {%{}, []}, %{}, map)

    Enum.reduce(acc, %{}, fn {{file, key}, activity}, files ->
      Map.update(files, file, %{key => activity}, &Map.put(&1, key, activity))
    end)
  end

  defp in_turn(env), do: fn list, fun -> Enum.map(list, &fun.(&1, env)) end

  defp reach([], _env, _own, acc, _seen, _map), do: acc

  defp reach(methods, env, own, {acc, outside}, seen, map) do
    seen = Enum.reduce(methods, seen, &Map.put(&2, &1.id, true))
    in_classes? = env[:in_classes] == true

    {acc, next, outside} =
      methods
      |> map.(fn m, env ->
        built(m, if(in_classes?, do: Map.put(env, :in_classes, true), else: env), own)
      end)
      |> Enum.reduce({acc, [], outside}, fn
        nil, state ->
          state

        {placed, refs}, {acc, next, outside} ->
          acc =
            Enum.reduce(placed, acc, fn {place, activity}, acc ->
              Map.put(acc, place, activity)
            end)

          # Methods of other beans are built in their bean's file.
          refs = Enum.reject(refs, &match?({:bean, _, _}, &1))

          {inside, more} =
            Enum.split_with(refs, &(in_classes? or not match?({:class, _, _}, &1)))

          {acc, next ++ Enum.map(inside, &target/1), outside ++ Enum.map(more, &target/1)}
      end)

    next =
      next
      |> Enum.reject(&Map.has_key?(seen, &1.id))
      |> Enum.uniq_by(& &1.id)
      |> Enum.sort_by(& &1.id)

    reach(next, env, own, {acc, outside}, seen, map)
  end

  # The activities of `m` where they go, its own first, and what they
  # reach; `nil` if it has no control flow.
  defp built(m, env, own) do
    case with_helpers(m, env, own) do
      nil ->
        nil

      {activity, refs} ->
        {placed, refs} = variants(m, env, own, refs)
        {[{place(m, env), activity} | placed], refs}
    end
  end

  # The activities of `m` for objects of the classes below its own that
  # run it with other targets (see `SdmapReach.Dispatch.variants/1`), under
  # its key and that of the class (see `variant/3`), in order.
  defp variants(m, env, own, refs) do
    {placed, refs} =
      for class <- env |> Map.get(:variants, %{}) |> Map.get(m.id, []),
          key = variant(m, class, env),
          key != nil,
          {activity, more} <- [with_helpers(m, Map.put(env, :this, class), own)],
          reduce: {[], refs} do
        {placed, refs} -> {[{place(m, env, key), activity} | placed], refs ++ more}
      end

    {Enum.reverse(placed), refs}
  end

  # The key of the activity of `m` for objects of `class`, if it has one:
  # its own and the class's number, such as "12@40".
  defp variant(m, class, env) do
    with [_ | _] = classes <- env |> Map.get(:variants, %{}) |> Map.get(m.id),
         true <- Enum.any?(classes, &(&1.id == class.id)),
         n when n != nil <- env.numbers[class.id] do
      key(m, env) <> "@" <> Integer.to_string(n)
    else
      _ -> nil
    end
  end

  # Where an activity goes: under its key in the bean's file, or in the
  # file of its class.
  defp place(m, env, key \\ nil) do
    key = key || key(m, env)
    if env[:in_classes] == true, do: {class_file(m, env), key}, else: key
  end

  defp target({:class, _file, element}), do: element
  defp target({:bean, _file, element}), do: element
  defp target(%SdmapSdk.Element{} = element), do: element

  @doc """
  The methods that each anonymous class (`Outer$1`) declares, by the key
  of the class, from `by_key`: those an activity opens where the code
  creates the class. Constructors and synthetic methods are left out.
  """
  @spec anonymous_classes(%{String.t() => SdmapSdk.Element.t()}) ::
          %{String.t() => [SdmapSdk.Element.t()]}
  def anonymous_classes(by_key) do
    for {key, %SdmapSdk.Element{type: "function"} = m} <- by_key,
        [class, _] = String.split(key, "#", parts: 2),
        class =~ ~r/\$\d+$/,
        m.attributes["kind"] != "constructor",
        not synthetic?(m),
        reduce: %{} do
      acc -> Map.update(acc, class, [m], &[m | &1])
    end
  end

  @doc """
  The file (`c-` and a digest) that holds the activities of the methods
  of the class of `method`, if that class is no bean, otherwise `nil`.
  """
  @spec class_file(SdmapSdk.Element.t(), env()) :: String.t() | nil
  def class_file(%SdmapSdk.Element{parent: parent}, env) when is_binary(parent),
    do: env |> Map.get(:classes, %{}) |> Map.get(parent)

  def class_file(_method, _env), do: nil

  # Realization links by which code leaves the application: it calls,
  # sends, writes, or reads a dataset.
  @leaving ~w(requests publishes writes)

  @doc """
  The effects outside the application of each method, by its id: those
  of the contracts it `requests`, `publishes` to or `writes`, and of the
  datasets it `reads` (`direct`), with the messages that the contracts it
  requests or publishes to carry (`carries` links, see the
  specification): a request goes out with the call, a response comes in
  (shape `message`), except those of a request, which only the call
  itself shows (`by_contract`); and those of all the methods it calls,
  directly or through others, also through dispatch, to the methods that
  the places of the call reach (`reached`, see
  `SdmapReach.Dispatch.reached/2`, so that a call has the effects its
  activity shows) or, where that is not known, to the methods in
  `implementations` (see `SdmapReach.Dispatch.implementations/2`), and through
  the callbacks of its accesses (see `SdmapUml.Aspects.callbacks/2`), with its
  direct ones (`all`); each sorted. Contracts that the output does not
  show are named "…"; the same gRPC method in several namespaces is one
  effect (see `SdmapUml.Build.same_operations/1`). Methods without any are
  left out.

  A table that a query reaches only through joins of associations is a
  joined effect (see `t:joined/0`): where the effect of its root's table
  is shown too, the page shows it as one of that effect's joins
  (`effects_json/2`).

  The calls form a graph that may have cycles: the effects are those of
  its strongly connected components, each computed once, in the order
  in which Tarjan's algorithm finds them, so that a component comes after
  the components it calls. That is linear in the calls.

  Code that several applications share is in the map once and has the
  effects of each of them. A chain is in one application (rule 9 of
  following a chain in the specification): `elsewhere` holds, for each of
  these applications, the effects on the contracts that shared code uses
  for the others instead (`SdmapReach.others/2`), without those that a
  contract of its own has too, such as a message both carry. The activity
  of a method of that application leaves them out.

  Where something intercepts a call, as `intercepted` tells by the ids of
  the calling and the called method (`SdmapWebmap.Activity.Aspects.running/4`),
  the effects of the call are those of what it runs, under the key
  `{called method, what it runs}`.

  Code that goes on to what it intercepts, as `proceeds` tells
  (`SdmapUml.Sequence.proceeds/2`), has its effects also apart: under
  `{:ahead, id}` those before it goes on, under `{:behind, id}` those
  after it. A method that goes on for it counts in the same way.
  """
  @spec effects(
          [SdmapSdk.Link.t()],
          %{String.t() => SdmapSdk.Element.t()},
          %{String.t() => [SdmapSdk.Element.t()]},
          %{{String.t(), String.t()} => [String.t()]},
          (String.t(), String.t() -> [String.t()] | nil),
          SdmapUml.Sequence.proceeds()
        ) :: effects()
  def effects(
        links,
        by_id,
        implementations,
        reached \\ %{},
        intercepted \\ fn _, _ -> nil end,
        proceeds \\ %{}
      ) do
    carried = carried(links, by_id)
    served = served(links, by_id, carried)

    callbacks = SdmapUml.Aspects.callbacks(by_id, links)
    runs = runs_for(callbacks)
    entity_tables = entity_tables(links, by_id)
    same = SdmapUml.Build.same_operations(Map.values(by_id))
    canon = fn l -> %{l | to: Map.get(same, l.to, l.to)} end

    found =
      for l <- links,
          leaves?(l, by_id),
          e <- [
            joined(l, effect(canon.(l), by_id, served), entity_tables)
            | method_messages(l, carried)
          ],
          from <- accessing(l, runs),
          do: {from, e, l}

    request_messages =
      for l <- links, l.type in ["requests", "publishes"], e <- messages(l, carried), do: e

    all =
      (Enum.map(found, &elem(&1, 1)) ++ request_messages)
      |> Enum.uniq()
      |> Enum.sort_by(&effect_order/1)

    bit = all |> Enum.with_index() |> Map.new(fn {e, i} -> {e, 1 <<< i} end)

    sides = sides(links, proceeds)

    direct = direct(found, bit, sides)

    {reached, entered} =
      if direct == %{} do
        {%{}, %{}}
      else
        calls =
          for %{type: "calls", from: f} = l <- links,
              to <- called(l, by_id, implementations, reached),
              at <- [f | sides.(f, l)],
              do: {at, going_on(at, to, proceeds)}

        callbacks = callback_edges(callbacks, sides)
        edges = through(calls, intercepted) ++ callbacks

        # Only the methods that reach one with effects matter.
        callers = Enum.group_by(edges, &elem(&1, 1), &elem(&1, 0))
        relevant = upward(Map.keys(direct), callers, MapSet.new(Map.keys(direct)))

        succ =
          for {f, t} <- edges,
              MapSet.member?(relevant, f) and MapSet.member?(relevant, t),
              reduce: %{} do
            acc -> Map.update(acc, f, [t], &[t | &1])
          end
          |> Map.new(fn {f, ts} -> {f, ts |> Enum.uniq() |> Enum.sort()} end)

        kept = Enum.group_by(callbacks, &elem(&1, 0), &elem(&1, 1))

        serving =
          links |> SdmapReach.Entries.by_method(by_id, implementations) |> by_way_of(edges)

        entered =
          for {method, graph} <- SdmapReach.Entries.behind(serving, succ, kept), into: %{} do
            found = Closure.closure(graph, Map.take(direct, Map.keys(graph)))
            {method, Map.new(graph, fn {id, _to} -> {id, Map.get(found, id, 0)} end)}
          end

        {Closure.closure(succ, direct), entered}
      end

    {joined, roots} = join_roots(all)

    by_contract =
      for l <- links,
          l.type in ["requests", "publishes"],
          e <- [effect(canon.(l), by_id, served) | messages(l, carried)],
          reduce: %{} do
        acc -> Map.update(acc, l.to, bit[e], &(&1 ||| bit[e]))
      end

    %{
      all: List.to_tuple(all),
      by_method:
        Map.new(reached, fn {id, mask} -> {id, {direct_of(direct, id) &&& mask, mask}} end),
      by_contract: by_contract,
      entered: entered,
      elsewhere: elsewhere(found, links, by_id, bit),
      joined: joined,
      roots: roots
    }
  end

  # The calls of the entries (`SdmapReach.Entries.by_method/3`), also by
  # way of the nodes that stand for calls that something intercepts.
  defp by_way_of(serving, edges) do
    nodes =
      for {_from, {id, running} = node} when is_list(running) <- edges, uniq: true, do: {id, node}

    nodes = Enum.group_by(nodes, &elem(&1, 0), &elem(&1, 1))
    with_nodes = fn ids -> ids ++ Enum.flat_map(ids, &Map.get(nodes, &1, [])) end

    Map.new(serving, fn {method, calls} ->
      {method, Map.new(calls, fn {from, ids} -> {from, with_nodes.(ids)} end)}
    end)
  end

  # What a call that something intercepts does directly is what the called
  # method does.
  defp direct_of(direct, {id, running}) when is_list(running), do: Map.get(direct, id, 0)
  defp direct_of(direct, id), do: Map.get(direct, id, 0)

  # On which sides of the place where a method goes on to what it
  # intercepts it follows a link, as the keys of its effects there (see
  # `effects/6`); a callback runs where the method accesses its data.
  defp sides(links, proceeds) do
    accesses =
      for %{from: from, attributes: %{"lifecycle" => _}} = l <- links,
          at = proceeds[from],
          side <- SdmapUml.Sequence.sides(at, l),
          uniq: true,
          do: {from, side}

    accesses = Enum.group_by(accesses, &elem(&1, 0), fn {from, side} -> {side, from} end)

    &sides(&1, &2, proceeds, accesses)
  end

  defp sides(from, %{from: from} = link, proceeds, _accesses) when is_map_key(proceeds, from),
    do: for(side <- SdmapUml.Sequence.sides(proceeds[from], link), do: {side, from})

  defp sides(from, _link, _proceeds, accesses), do: Map.get(accesses, from, [])

  # What each method does itself, as a bit set, also on each side.
  defp direct(found, bit, sides) do
    for {from, e, l} <- found, at <- [from | sides.(from, l)], reduce: %{} do
      acc -> Map.update(acc, at, bit[e], &(&1 ||| bit[e]))
    end
  end

  # A method that goes on for the code that calls it has its own sides.
  defp going_on({side, _id}, to, proceeds) when is_map_key(proceeds, to), do: {side, to}
  defp going_on(_from, to, _proceeds), do: to

  # The effects that a chain in each application that shares code does
  # not have (see `effects/4`), as bit sets.
  defp elsewhere(found, links, by_id, bit) do
    case SdmapReach.homes(links, &by_id[&1]) do
      [] -> %{}
      homes -> elsewhere(found, links, by_id, bit, homes)
    end
  end

  defp elsewhere(found, links, by_id, bit, homes) do
    steps =
      for(l <- links, target = by_id[l.to], do: {l, target})
      |> Enum.group_by(fn {l, _target} -> l.from end)

    {there, here} =
      for {_from, e, l} <- found,
          %SdmapSdk.Element{source: source} = contract <- [by_id[l.to]],
          source in homes,
          reduce: {%{}, %{}} do
        {there, here} ->
          others = SdmapReach.others(steps[l.from], contract)
          {Enum.reduce(others, there, &with_bit(&2, &1, bit[e])), with_bit(here, source, bit[e])}
      end

    Map.new(there, fn {home, mask} -> {home, mask &&& bnot(Map.get(here, home, 0))} end)
  end

  defp with_bit(masks, home, bit), do: Map.update(masks, home, bit, &(&1 ||| bit))

  # Effects in the order of their names, a joined table after the same
  # table read directly.
  defp effect_order({:joined, effect, roots}), do: {effect, 1, roots}
  defp effect_order(effect), do: {effect, 0, []}

  # The tables that each entity class `maps` to, by the class's key.
  defp entity_tables(links, by_id) do
    for %{type: "maps", from: from, to: to} <- links,
        %SdmapSdk.Element{key: key} <- [by_id[from]],
        Map.has_key?(by_id, to),
        reduce: %{} do
      acc -> Map.update(acc, key, [to], &[to | &1])
    end
  end

  # A read of a table that only joins reach, as a joined effect with the
  # tables of the joins' root entities; any other effect as it is.
  defp joined(%{type: "reads", attributes: %{"via" => [_ | _] = via} = attrs}, effect, tables)
       when not is_map_key(attrs, "named") do
    roots =
      via
      |> Enum.flat_map(&Map.get(tables, &1["entity"], []))
      |> Enum.uniq()
      |> Enum.sort()

    if roots == [], do: effect, else: {:joined, effect, roots}
  end

  defp joined(_link, effect, _tables), do: effect

  # The bit set of the joined effects among `all`, and for each one's
  # index the bits of the effects of its root tables, in order.
  defp join_roots(all) do
    indexed = Enum.with_index(all)

    tables =
      for {{_, _, "table", _, _, id}, i} <- indexed, reduce: %{} do
        acc -> Map.update(acc, id, [1 <<< i], &(&1 ++ [1 <<< i]))
      end

    for {{:joined, _effect, roots}, i} <- indexed, reduce: {0, %{}} do
      {mask, acc} ->
        {mask ||| 1 <<< i, Map.put(acc, i, Enum.flat_map(roots, &Map.get(tables, &1, [])))}
    end
  end

  # The calls, each that something intercepts by way of a node of its own,
  # shared by the calls that pass the same.
  defp through(calls, intercepted) do
    passing =
      for {from, to} <- calls,
          do: {from, to, if(is_binary(to), do: intercepted.(caller(from), to))}

    running = for {_from, to, [_ | _] = ids} <- passing, uniq: true, do: {to, ids}

    for({from, to, ids} <- passing, do: {from, if(ids in [nil, []], do: to, else: {to, ids})}) ++
      for({_to, ids} = call <- Enum.sort(running), id <- ids, do: {call, id})
  end

  defp caller({_side, id}), do: id
  defp caller(id), do: id

  # A method that accesses data through the life of entity objects runs
  # the callback methods there, as if it called them.
  defp callback_edges(callbacks, sides) do
    for {from, frames} <- callbacks,
        %{before: before, after: later} <- frames,
        %{link: %{from: callback} = link} <- before ++ later,
        at <- [from | sides.(from, link)],
        uniq: true,
        do: {at, callback}
  end

  # For the code of each callback, the methods it runs for, each with the
  # entities of the access.
  defp runs_for(callbacks) do
    for {method, frames} <- callbacks,
        %{before: before, after: later, entities: entities} <- frames,
        %{link: %{from: code}} <- before ++ later,
        reduce: %{} do
      acc -> Map.update(acc, code, [{method, entities}], &[{method, entities} | &1])
    end
  end

  # Who accesses along a link: its code, or, for an access of a callback
  # for some entities alone (`entities`), the methods it runs for there.
  defp accessing(%{from: from, attributes: %{"entities" => scoped}}, runs) do
    for {method, entities} <- Map.get(runs, from, []),
        Enum.any?(scoped, &(&1 in entities)),
        uniq: true,
        do: method
  end

  defp accessing(%{from: from}, _runs), do: [from]

  # The methods that call those in `ids`, directly or through others,
  # with `seen`.
  defp upward([], _callers, seen), do: seen

  defp upward(ids, callers, seen) do
    next =
      for id <- ids,
          c <- Map.get(callers, id, []),
          not MapSet.member?(seen, c),
          uniq: true,
          do: c

    upward(next, callers, Enum.reduce(next, seen, &MapSet.put(&2, &1)))
  end

  # The method that serves each operation (the first by id of those that
  # expose it), for operations that carry no messages the map knows: a
  # call names the structure of that method's parameters (see
  # SdmapWebmap.Uml) as `method:` and its id.
  defp served(links, by_id, carried) do
    links
    |> Enum.filter(
      &(&1.type == "exposes" and not Map.has_key?(carried, &1.to) and
          match?(%SdmapSdk.Element{type: "function"}, by_id[&1.from]))
    )
    |> Enum.sort_by(&{&1.to, &1.from})
    |> Enum.reduce(%{}, fn l, acc -> Map.put_new(acc, l.to, l.from) end)
  end

  defp effect(%{type: type, to: to}, by_id, served) do
    dir = if type == "reads", do: "in", else: "out"

    case by_id[to] do
      nil ->
        {@hidden, nil, "other", dir, nil, nil}

      %SdmapSdk.Element{id: id, name: name, type: t} = element ->
        tech = technology(element)
        name = if tech == "file", do: file_name(element), else: name
        shape = shape(element, t, tech)
        {name, tech, shape, dir, effect_data(shape, id, served), id}
    end
  end

  # The structure an effect names (see SdmapWebmap.Uml): a table its data
  # model, by its id; a call the parameters of the method that serves it.
  defp effect_data("table", id, _served), do: "table:" <> id

  defp effect_data("call", id, served) do
    case served[id] do
      nil -> nil
      method -> "method:" <> method
    end
  end

  defp effect_data(_shape, _id, _served), do: nil

  @doc """
  What starts each method from outside, by the method's id: for each
  contract it `exposes` or `listens` on, the messages of the contract's
  `carries` links, as effects of shape `message`, with the contract's
  technology. The request comes in (`in`), the response goes out
  (`out`): the other way round than for the side that requests. For each
  file trigger it `handles` (a folder whose arriving files start it), the
  folder with the patterns of its files, as an effect of shape `trigger`
  that comes in: the page draws it as an accept event action. They are
  no effects of the method (see `effects/3`): offering a contract does
  not leave the application.
  """
  @spec offered([SdmapSdk.Link.t()], %{String.t() => SdmapSdk.Element.t()}) ::
          %{String.t() => [effect()]}
  def offered(links, by_id) do
    carried = carried(links, by_id)

    messages =
      for l <- links, l.type in ["exposes", "listens"], Map.has_key?(carried, l.to) do
        {l.from,
         for(
           {name, tech, shape, dir, data, id} <- carried[l.to],
           do: {name, tech, shape, opposite(dir), data, id}
         )}
      end

    triggers =
      for %{type: "handles", from: from, to: to} <- links,
          %SdmapSdk.Element{type: "trigger"} = t <- [by_id[to]],
          technology(t) == "file",
          do: {from, [{file_name(t), "file", "trigger", "in", nil, t.id}]}

    (messages ++ triggers)
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Map.new(fn {id, lists} -> {id, lists |> Enum.concat() |> Enum.uniq() |> Enum.sort()} end)
  end

  # A file, or a folder with the patterns of its files:
  # `/exchange/invoices/ *.xml`.
  defp file_name(%SdmapSdk.Element{name: name, attributes: attributes}) do
    case get_in(attributes, ["file", "patterns"]) do
      [_ | _] = patterns -> name <> " " <> Enum.join(patterns, ", ")
      _ -> name
    end
  end

  defp opposite("in"), do: "out"
  defp opposite("out"), do: "in"

  # The messages each contract carries, as effects with the contract's
  # technology: for each element id, those of its `carries` links, sorted.
  defp carried(links, by_id) do
    links
    |> Enum.filter(&(&1.type == "carries" and Map.has_key?(by_id, &1.to)))
    |> Enum.group_by(& &1.from, fn l ->
      tech = by_id |> Map.get(l.from) |> technology()
      message = by_id[l.to]
      data = if message.type == "data_type", do: message.key
      {message.name, tech, "message", message_direction(l.attributes), data, message.id}
    end)
    |> Map.new(fn {id, list} -> {id, list |> Enum.uniq() |> Enum.sort()} end)
  end

  defp message_direction(%{"role" => "response"}), do: "in"
  defp message_direction(_attributes), do: "out"

  # The messages that go out or come in with a request or publication.
  defp messages(%{type: type, to: to}, carried) when type in ["requests", "publishes"],
    do: Map.get(carried, to, [])

  defp messages(_link, _carried), do: []

  # As `messages/2`, but without those of a request: only the request
  # action itself and the handler's activity show them.
  defp method_messages(%{type: "requests"}, _carried), do: []
  defp method_messages(link, carried), do: messages(link, carried)

  defp technology(%SdmapSdk.Element{attributes: %{"contract" => %{"technology" => tech}}})
       when is_binary(tech),
       do: tech

  defp technology(_element), do: nil

  # A file of the technology `file` whose path ends in a slash is a folder.
  defp shape(element, "dataset", "file") do
    if folder?(element), do: "folder", else: "file"
  end

  defp shape(%{attributes: a}, "dataset", tech) do
    if a["shape"] == "table" or is_map_key(a, "graph"), do: "table", else: shape("dataset", tech)
  end

  defp shape(_element, type, tech), do: shape(type, tech)

  defp shape("dataset", tech) when tech in ["folder", "directory"], do: "folder"
  defp shape("dataset", _tech), do: "records"
  defp shape("operation", _tech), do: "call"
  defp shape("channel", _tech), do: "channel"
  defp shape(_type, _tech), do: "other"

  defp folder?(%SdmapSdk.Element{attributes: attributes}) do
    path = get_in(attributes, ["file", "path"]) || get_in(attributes, ["contract", "address"])
    is_binary(path) and String.ends_with?(path, "/")
  end

  defp leaves?(%{type: type}, _by_id) when type in @leaving, do: true

  defp leaves?(%{type: "reads", to: to}, by_id) do
    case by_id[to] do
      %{type: "dataset"} -> true
      nil -> true
      _ -> false
    end
  end

  defp leaves?(_link, _by_id), do: false

  # Whether a method is a boundary: it has effects of its own and calls no
  # further code of the application.
  defp boundary?(nil, _env), do: false

  defp boundary?(%SdmapSdk.Element{id: id}, env) do
    case env |> Map.get(:effects, %{by_method: %{}}) |> Map.fetch!(:by_method) |> Map.get(id) do
      {direct, _all} when direct != 0 ->
        not MapSet.member?(Map.get(env, :calling, MapSet.new()), id)

      _ ->
        false
    end
  end

  # The effects of a call of `target`: its direct ones and all it
  # reaches, as bit sets (see `effects/4`), without those that a chain in
  # the application of the calling method does not have.
  defp leaving(nil, _env), do: {0, 0}

  defp leaving(%SdmapSdk.Element{} = method, env), do: method |> called_id(env) |> found(env)

  # The effects kept under a key (see `effects/6`), as `leaving/2` gives
  # them.
  defp found(id, env) do
    effects = Map.get(env, :effects, %{by_method: %{}})

    case {for_entry(Map.get(effects.by_method, id), id, effects, env), foreign(effects, env)} do
      {nil, _there} -> {0, 0}
      {masks, 0} -> masks
      {{direct, all}, there} -> {direct &&& bnot(there), all &&& bnot(there)}
    end
  end

  # The effects of a method's activity: its own, and further in those of
  # the code that intercepts it.
  defp own_effects(method, env) do
    {direct, _all} = leaving(method, env)

    round =
      case env do
        %{aspects: %{} = index, effects: %{by_method: by_method}} ->
          for id <- Aspects.own_code(index, method.id),
              {_direct, all} <- [by_method[id]],
              reduce: 0,
              do: (set -> set ||| all)

        _ ->
          0
      end

    {direct, direct ||| round}
  end

  # The key of a method's effects where the method whose activity is built
  # calls it (see `effects/6`).
  defp called_id(%{id: id, parent: class}, %{aspects: %{} = index, caller: caller}) do
    case caller.id != id && Aspects.running(index, id, class, caller) do
      [_ | _] = running -> {id, running}
      _ -> id
    end
  end

  defp called_id(%{id: id}, _env), do: id

  # In the activity of a method that runs for entries alone, what a call
  # reaches for them.
  defp for_entry({direct, all}, id, %{entered: entered}, %{caller: %SdmapSdk.Element{id: caller}}) do
    case entered do
      %{^caller => %{^id => found}} -> {direct, found}
      _ -> {direct, all}
    end
  end

  defp for_entry(masks, _id, _effects, _env), do: masks

  # The effects that a chain in the application of the method whose
  # activity is built does not have (see `effects/4`), as a bit set: none
  # in a map without shared code, and none for shared code itself.
  defp foreign(%{elsewhere: by_home}, %{caller: %SdmapSdk.Element{source: source}}),
    do: Map.get(by_home, source, 0)

  defp foreign(_effects, _env), do: 0

  # The effects of an action as JSON: as `effects_json/2`, but a message
  # from the action's side: what it sends goes in, what it receives comes
  # out.
  defp action_effects_json(effects, env) do
    for e <- effects_json(effects, env) do
      case e do
        [name, tech, "message", dir | rest] -> [name, tech, "message", opposite(dir) | rest]
        other -> other
      end
    end
  end

  # Effects as JSON: `[name, technology, shape, direction, deep]` each,
  # the direct ones first (`deep` 0), then the others (`deep` 1); at most
  # @max_effects, then the number of all of them if there are more. A
  # joined table whose root's table is among them is one of its joins.
  defp effects_json({0, 0}, _env), do: []

  defp effects_json({direct, all}, env) do
    table = env.effects.all
    {hidden, joins} = fold_joins(all, env.effects)
    ctx = {table, env.numbers, joins}
    own = lowest(direct &&& bnot(hidden), @max_effects, 0, ctx)
    more = lowest(all &&& bnot(direct ||| hidden), @max_effects - length(own), 1, ctx)
    items = own ++ more
    n = count(all &&& bnot(hidden))
    if n > length(items), do: items ++ [n], else: items
  end

  # The joined effects of a bit set that join a root table of the set (to
  # the first such root), and for each root's index the number of tables
  # it joins.
  defp fold_joins(set, effects) do
    joined = set &&& Map.get(effects, :joined, 0)

    {hidden, by_root} =
      for i <- bit_indexes(joined, 0),
          root = Enum.find(effects.roots[i], &((set &&& &1) != 0)),
          root != nil,
          reduce: {0, %{}} do
        {hidden, acc} ->
          {:joined, {_, _, _, _, _, id}, _} = elem(effects.all, i)
          r = bit_index(root, 0)
          {hidden ||| 1 <<< i, Map.update(acc, r, MapSet.new([id]), &MapSet.put(&1, id))}
      end

    {hidden, Map.new(by_root, fn {r, ids} -> {r, MapSet.size(ids)} end)}
  end

  defp bit_indexes(0, _i), do: []

  defp bit_indexes(set, i) do
    low = set &&& -set
    at = bit_index(low, i)
    [at | bit_indexes(bxor(set, low) >>> (at - i + 1), at + 1)]
  end

  # The effects of the `n` lowest bits of a bit set, as JSON.
  defp lowest(0, _n, _deep, _ctx), do: []
  defp lowest(_set, 0, _deep, _ctx), do: []

  defp lowest(set, n, deep, {all, numbers, joins} = ctx) do
    low = set &&& -set
    i = bit_index(low, 0)

    [
      effect_json(elem(all, i), deep, numbers, Map.get(joins, i, 0))
      | lowest(bxor(set, low), n - 1, deep, ctx)
    ]
  end

  defp bit_index(1, i), do: i
  defp bit_index(b, i) when (b &&& 0xFFFFFFFF) == 0, do: bit_index(b >>> 32, i + 32)
  defp bit_index(b, i), do: bit_index(b >>> 1, i + 1)

  # The number of bits set.
  defp count(set) do
    for <<byte <- :binary.encode_unsigned(set)>>, reduce: 0 do
      acc -> acc + elem(@bits, byte)
    end
  end

  # `[name, technology, shape, direction, deep]`, then the key of the
  # message's structure (or `nil`) and the element's number, if the
  # output shows the element, then the number of tables it joins, if any.
  defp effect_json(effect, deep, numbers, joins \\ 0)

  defp effect_json({:joined, effect, _roots}, deep, numbers, joins),
    do: effect_json(effect, deep, numbers, joins)

  defp effect_json({name, tech, shape, dir, data, id}, deep, numbers, 0) do
    case {data, id && numbers[id]} do
      {nil, nil} -> [name, tech, shape, dir, deep]
      {data, nil} -> [name, tech, shape, dir, deep, data]
      {data, n} -> [name, tech, shape, dir, deep, data, n]
    end
  end

  defp effect_json({name, tech, shape, dir, data, id}, deep, numbers, joins),
    do: [name, tech, shape, dir, deep, data, id && numbers[id], joins]

  # The methods a call leads to: of a dispatched one those its places
  # reach, where that is known, else the called one and all that override or
  # implement it.
  defp called(%{from: f, to: t} = link, by_id, implementations, reached) do
    code? = &match?(%{attributes: %{"control_flow" => %{}}}, by_id[&1])
    below = Enum.map(Map.get(implementations, t, []), & &1.id)
    SdmapReach.Dispatch.followed(link, reached[{f, t}], below, code?)
  end

  @doc """
  The key of a method's activity in the file of its bean: its element
  number, or for a helper that the output shows nowhere `~` and the start
  of its element id.
  """
  @spec key(SdmapSdk.Element.t(), env()) :: String.t()
  def key(%SdmapSdk.Element{id: id}, env) do
    case env.numbers[id] do
      nil -> "~" <> binary_part(id, 0, min(12, byte_size(id)))
      n -> Integer.to_string(n)
    end
  end

  defp with_helpers(%SdmapSdk.Element{attributes: attributes} = method, env, own) do
    case Map.get(attributes, "control_flow") do
      %{"nodes" => [_ | _], "edges" => edges} = flow when is_list(edges) ->
        %{"nodes" => nodes} =
          flow =
          flow |> SdmapUml.Lambdas.at_runs(steps(attributes, "chain")) |> SdmapUml.Cleanups.once()

        placement = placement(method, env)

        {activity, helpers, {requests, objects}} =
          activity(nodes, flow, attributes, Map.put(env, :caller, method), own, placement)

        activity =
          case own_effects(method, env) do
            {0, 0} -> activity
            effects -> Map.put(activity, "effects", effects_json(effects, env))
          end

        activity = with_aspects(activity, method, env, {requests, objects})

        case env |> Map.get(:offered, %{}) |> Map.get(method.id, []) do
          [] ->
            {activity, helpers}

          list ->
            {Map.put(activity, "messages", Enum.map(list, &effect_json(&1, 0, env.numbers))),
             helpers}
        end

      _ ->
        nil
    end
  end

  # The nodes of code that never runs, behind a call that never returns:
  # they have no edges.
  defp unreached(nodes, flow) do
    linked =
      Enum.flat_map(flow["edges"], &[&1["from"], &1["to"]]) ++
        Enum.map(Map.get(flow, "regions", []), & &1["handler"])

    Map.keys(nodes) -- [0 | linked]
  end

  # The frames of cross-cutting behaviour (see `SdmapWebmap.Activity.Aspects`):
  # `aspects` holds `own`, those around the whole activity, and `nodes`,
  # `[node, frames]` for each call with any, and, if any, `effects`,
  # `[node, effect, frames]` for each direct effect of a call that leaves
  # code with any, by its place in the node's effects (node -1 for those
  # of the activity). Left out where there are none.
  defp with_aspects(activity, method, env, {requests, objects}) do
    case Map.get(env, :aspects) do
      %{methods: m, contracts: c} = index
      when map_size(m) > 0 or map_size(c) > 0 or map_size(index.leaving) > 0 ->
        calls = calls(activity, method, index, env, {requests, objects})
        {activity, nodes} = activity |> marked(calls) |> with_steps(calls, env)

        framed(
          activity,
          Aspects.own(index, method.id),
          nodes,
          leaving_frames(activity, method, index, env, requests)
        )

      _ ->
        activity
    end
  end

  defp framed(activity, [], [], []), do: activity

  defp framed(activity, own, nodes, effects) do
    aspects = %{"own" => own, "nodes" => nodes}
    aspects = if effects == [], do: aspects, else: Map.put(aspects, "effects", effects)
    Map.put(activity, "aspects", aspects)
  end

  # A call that what intercepts it does not (always) let run says so.
  defp marked(activity, calls) do
    runs = for {i, _frames, runs} <- calls, runs != :always, into: %{}, do: {i, runs}

    Map.update!(activity, "nodes", fn nodes ->
      nodes |> Enum.with_index() |> Enum.map(fn {node, i} -> mark(node, runs[i]) end)
    end)
  end

  # The frames of the calls, and in the activity a step more for each side
  # of a call on which the code of a frame leaves the application. The
  # call then keeps what the method itself does.
  defp with_steps(activity, calls, env) do
    at = length(activity["nodes"])

    {framed, {_at, steps, alone}} =
      for {i, frames, runs} <- calls, frames != [], reduce: {[], {at, [], %{}}} do
        {framed, {at, steps, alone}} when frames == :none ->
          {framed, {at, steps, Map.put(alone, i, runs)}}

        {framed, {at, steps, alone}} ->
          {frames, {next, steps}} = Enum.map_reduce(frames, {at, steps}, &frame_json(&1, &2, env))
          alone = if next == at, do: alone, else: Map.put(alone, i, runs)
          {[[i, frames] | framed], {next, steps, alone}}
      end

    nodes =
      if alone == %{},
        do: activity["nodes"],
        else:
          (activity["nodes"]
           |> Enum.with_index()
           |> Enum.map(fn {node, i} -> alone(node, alone[i], env) end)) ++ Enum.reverse(steps)

    {%{activity | "nodes" => nodes}, Enum.reverse(framed)}
  end

  defp alone(node, nil, _env), do: node

  defp alone([_, _, _, target | _] = node, runs, env) do
    effects = if runs == :never, do: {0, 0}, else: found(env.ids[target], env)
    List.update_at(node, 6, &List.replace_at(&1, 1, action_effects_json(effects, env)))
  end

  # A frame with the numbers of its steps before and after the call, if it
  # has any. The frame of callbacks is JSON already.
  defp frame_json(json, acc, _env) when is_list(json), do: {json, acc}

  defp frame_json(%{json: json} = frame, {at, steps}, env) do
    {before, later} = Aspects.sides(frame, Map.get(env, :effects, %{by_method: %{}}).by_method)
    several? = length(frame.entries) > 1

    [before, later] =
      for {side, entries} <- [{"before", before}, {"after", later}] do
        for {entry, key} <- entries,
            effects = found(key, env),
            effects != {0, 0},
            do: step_json(side <> " proceed()", entry, effects, several?, env)
      end

    if before == [] and later == [] do
      {json, {at, steps}}
    else
      middle = at + length(before)
      next = middle + length(later)
      numbers = [Enum.to_list(at..(middle - 1)//1), Enum.to_list(middle..(next - 1)//1)]
      {json ++ numbers, {next, Enum.reverse(before ++ later, steps)}}
    end
  end

  # What code does on one side of what it intercepts, as an action that
  # opens the code's activity. In a frame of several methods it names its
  # own.
  defp step_json(label, entry, effects, several?, env) do
    id = entry.link.from
    label = if several? and entry.method, do: entry.method <> "() " <> label, else: label
    mark = if several?, do: SdmapUml.Aspects.mark(entry.runs), else: ""
    code = env.by_id[id]
    n = env.numbers[id]
    file = n && (file(n, env) || (code && class_file(code, env)))
    ["action", nil, label <> mark, n, [], [], [file, action_effects_json(effects, env)]]
  end

  defp mark(node, nil), do: node

  defp mark(node, runs) do
    List.update_at(node, 2, &(&1 <> SdmapUml.Aspects.mark(runs)))
  end

  # The calls that something may intercept, with their frames. A call that
  # makes a request (see `request/3`) is no call of its handler's method:
  # its frames are those of what it leaves by. A call in the branch for a
  # class of object (`objects`) has the frames for that class.
  defp calls(activity, method, index, env, {requests, objects}) do
    for {[kind, _line, _text, target | _], i} <- Enum.with_index(activity["nodes"]),
        kind == "action" and is_integer(target) and not MapSet.member?(requests, i),
        callee = env.ids[target],
        callee != nil do
      {frames, runs} =
        Aspects.call(index, callee, parent_of(callee, env), method, & &1, objects[i])

      # The other branches may have frames: this one shows only its own.
      free? = frames == [] and is_map_key(objects, i) and is_map_key(index.methods, callee)
      {i, if(free?, do: :none, else: frames), runs}
    end
  end

  # The frames of the direct effects of the activity and of its calls
  # that leave code (see `SdmapWebmap.Activity.Aspects.leaving/3`).
  defp leaving_frames(activity, method, index, env, requests) do
    own = effect_frames(-1, method.id, Map.get(activity, "effects", []), index, env)

    calls =
      for {[kind, _line, _text, target, _ins, _outs, [_file, effects] | _], i} <-
            Enum.with_index(activity["nodes"]),
          kind in ["action", "lambda"],
          callee = if(MapSet.member?(requests, i), do: method.id, else: env.ids[target]),
          callee != nil,
          frame <- effect_frames(i, callee, effects, index, env),
          do: frame

    own ++ calls
  end

  defp effect_frames(node, method_id, effects, index, env) do
    for {[_name, _tech, _shape, _dir, 0, _data, n | _], e} <- Enum.with_index(effects),
        is_integer(n),
        contract = env.ids[n],
        contract != nil,
        frames = Aspects.leaving(index, method_id, contract),
        frames != [],
        do: [node, e, frames]
  end

  defp parent_of(id, env) do
    case env.by_id[id] do
      %SdmapSdk.Element{parent: parent} -> parent
      _ -> nil
    end
  end

  defp activity(raw_nodes, flow, attributes, env, own, placement) do
    classified =
      raw_nodes
      |> Enum.with_index()
      |> Map.new(fn {n, i} -> {i, place_node(n, i, placement, env, own)} end)
      |> mechanics(attributes)
      |> returned_values(raw_nodes, attributes)

    {classified, ins} = used_fields(classified, raw_nodes, placement)
    {classified, ins} = pipelines(classified, ins, raw_nodes, attributes, env, own)

    {nodes, ins} =
      classified
      |> called_lambdas(raw_nodes, env, own)
      |> callbacks(raw_nodes, env, own)
      |> handed(raw_nodes, env, own)
      |> proceeding(attributes, env, own)
      |> loops(raw_nodes, attributes)
      |> creations(ins, raw_nodes, attributes, env, own)

    nodes = Map.drop(nodes, unreached(nodes, flow))

    edges =
      for %{"from" => f, "to" => t} = e <- flow["edges"],
          Map.has_key?(nodes, f) and Map.has_key?(nodes, t),
          uniq: true,
          do: {f, t, loop_guard(nodes[f], guard(e))}

    {nodes, edges} = own_ends(nodes, edges)
    {nodes, edges, flow, objects} = branch(nodes, edges, flow)
    graph = %{nodes: nodes, edges: edges, ins: ins, outs: %{}, attached: %{}}
    original = graph
    graph = detach(graph)
    {graph, rep} = fold(graph)
    kept = graph.nodes |> Map.keys() |> Enum.sort()
    index = kept |> Enum.with_index() |> Map.new()
    at = fn i -> resolve(Map.get(graph.attached, i, i), original, rep, index) end

    activity = %{
      "nodes" => Enum.map(kept, &node_json(&1, graph, env)),
      "edges" =>
        graph.edges
        |> Enum.map(&edge_json(&1, index))
        |> Enum.sort_by(fn [f, t, g | _] -> {f, t, g || ""} end),
      "regions" => regions(Map.get(flow, "regions", []), at, env),
      "params" => attributes |> Map.get("parameters", []) |> params(),
      "result" => result(Map.get(attributes, "returns")),
      "truncated" => Map.get(flow, "truncated") == true
    }

    requests =
      for {i, j} <- index,
          match?({:request, _, _, _, _}, graph.nodes[i]),
          into: MapSet.new(),
          do: j

    objects = for {i, key} <- objects, is_map_key(index, i), into: %{}, do: {index[i], key}
    {activity, helpers(kept, graph), {requests, objects}}
  end

  # Where the method's requests and publications are made (see
  # `SdmapUml.Requests`).
  defp placement(method, env) do
    case Map.get(env, :requests) do
      nil -> %{calls: %{}, joined: %{}, unplaced: []}
      index -> SdmapUml.Requests.place(method, index)
    end
  end

  # ---- Returns ----

  # Each return is an end of its own, named by the value it returns where
  # the data flow proves it: a parameter, a call (`getName()`), a field, a
  # number or `this`; a text constant stands as `"…"`, since it may hold a
  # secret. A return with a `text` has that instead: the value as its
  # language writes it.
  defp returned_values(nodes, raw_nodes, attributes) do
    names = Map.get(attributes, "parameter_names", [])
    raw = List.to_tuple(raw_nodes)

    Map.new(nodes, fn
      {i, {:end, line, nil}} ->
        n = elem(raw, i)
        {i, {:end, line, n["text"] || return_text(n["value"], raw, names)}}

      other ->
        other
    end)
  end

  defp return_text(%{"parameter" => p}, _raw, names), do: Enum.at(names, p)
  defp return_text(%{"constant" => "…"}, _raw, _names), do: ~s("…")
  defp return_text(%{"constant" => c}, _raw, _names), do: c
  defp return_text(%{"this" => true}, _raw, _names), do: "this"
  defp return_text(%{"field" => f, "of" => %{"this" => true}}, _raw, _names), do: f

  defp return_text(%{"field" => f, "of" => of}, raw, names) do
    case return_text(of, raw, names) do
      nil -> nil
      text -> text <> "." <> f
    end
  end

  defp return_text(%{"static" => s}, _raw, _names) do
    [class | rest] = String.split(s, "#")
    Enum.join([simple(class) | rest], ".")
  end

  defp return_text(%{"node" => j}, raw, _names) when is_integer(j) and j < tuple_size(raw) do
    case elem(raw, j) do
      %{"kind" => "call", "method" => m} when is_binary(m) -> call_text(method_name(m))
      %{"kind" => "create", "class" => c} when is_binary(c) -> "new " <> simple(c) <> "()"
      _ -> nil
    end
  end

  defp return_text(_value, _raw, _names), do: nil

  # A name with its arity (`load/1`) is no call as code writes it: only the
  # analyzer can say how it is written (`text`).
  defp call_text(name), do: if(String.contains?(name, "/"), do: nil, else: name <> "()")

  # A return ends its own path: its edge to the final node goes, and the
  # final node with it when nothing else reaches it.
  defp own_ends(nodes, edges) do
    edges = Enum.reject(edges, fn {f, _t, _g} -> match?({:end, _, _}, nodes[f]) end)
    reached = MapSet.new(edges, &elem(&1, 1))

    nodes =
      nodes
      |> Enum.reject(fn {i, n} -> n == {:final} and not MapSet.member?(reached, i) end)
      |> Map.new()

    {nodes, edges}
  end

  # A call that makes requests is a node of its own (see `request/3`); a
  # call of its fluent chain is part of it.
  defp place_node(n, i, placement, env, own) do
    cond do
      links = placement.calls[i] -> request(line(n), links, env)
      Map.has_key?(placement.joined, i) -> {:skip}
      true -> classify(n, env, own)
    end
  end

  # A field read that a later call is made on (its `on`): an input of that
  # call, not of the node after it. The object a getter is called on does not
  # show: what the getter reads does.
  defp used_fields(nodes, raw_nodes, placement) do
    for {i, j} <- field_users(raw_nodes),
        {:object, :in, text} <- [nodes[i]],
        j = Map.get(placement.joined, j, j),
        nodes[j] != {:skip},
        reduce: {nodes, %{}} do
      {nodes, ins} ->
        {Map.put(nodes, i, {:skip}), Map.update(ins, j, [text], &(&1 ++ [text]))}
    end
  end

  # The call that each field read is for, in the order of the reads: a call
  # takes the last read of its field that no call before it took.
  defp field_users(raw_nodes) do
    raw_nodes
    |> Enum.with_index()
    |> Enum.reduce({%{}, []}, fn
      {%{"kind" => "read", "field" => field}, i}, {open, users} ->
        {Map.update(open, field, [i], &[i | &1]), users}

      {%{"kind" => "call", "on" => %{"field" => field}}, j}, {open, users} ->
        case open do
          %{^field => [i | rest]} -> {%{open | field => rest}, [{i, j} | users]}
          _ -> {open, users}
        end

      _, acc ->
        acc
    end)
    |> elem(1)
    |> Enum.sort()
  end

  # A call that makes requests or publishes (`links`, see
  # `SdmapUml.Requests`): an action "contract → handler" that targets the
  # handler's method, with the contracts and their messages as effects; a
  # decision with a branch for each where several may handle it; "no
  # provider in the map" where nothing in the map does.
  defp request(line, links, env) do
    contract = contract_label(links, env)
    effects = Enum.reduce(links, 0, &(Map.get(env.effects.by_contract, &1.to, 0) ||| &2))
    effects = {effects, effects}

    mark =
      if Enum.all?(links, &(&1.attributes["heuristic"] == true)), do: " (heuristic)", else: ""

    request = fn h ->
      {:request, line, contract <> " → " <> handler_label(h, env) <> mark, env.numbers[h.id],
       effects}
    end

    case SdmapUml.Requests.handlers(links, env.requests) do
      [] ->
        {:request, line, contract <> " → no provider in the map" <> mark, nil, effects}

      [{h, _}] ->
        request.(h)

      handlers ->
        {:dispatch, line, contract <> mark,
         for({h, _} <- handlers, do: {class_label(h, env), request.(h), nil})}
    end
  end

  # The contracts' names (see `SdmapUml.Requests.contract_name/1`).
  defp contract_label(links, env) do
    links
    |> Enum.map(fn l ->
      case env.by_id[l.to] do
        nil -> @hidden
        contract -> SdmapUml.Requests.contract_name(contract)
      end
    end)
    |> Enum.uniq()
    |> Enum.join(" | ")
  end

  defp handler_label(h, env) do
    owner =
      case bean_of(h, env) do
        nil -> simple(owner_key(h, env) || h.key |> String.split("#") |> hd())
        bean -> name_of(bean, env)
      end

    args = if Map.get(h.attributes, "parameters", []) == [], do: "()", else: "(…)"
    owner <> "." <> (h.name |> String.split("(", parts: 2) |> hd()) <> args
  end

  defp edge_json({f, t, g}, index), do: [index[f], index[t], g]

  # The helpers and methods of classes that are no beans that the kept
  # nodes call, sorted.
  defp helpers(kept, graph) do
    kept
    |> Enum.flat_map(&called(graph.nodes[&1]))
    |> Enum.uniq_by(&target(&1).id)
    |> Enum.sort_by(&target(&1).id)
  end

  defp called({:fold, _, _, _, steps, _prepared}),
    do: for({_label, h, _effects, _end} <- steps, h != nil, do: h)

  defp called({:lambda, _, h, _effects, _end}) when h != nil, do: [h]
  defp called({:action, _, _, _, _, {:variant, nil, _key}}), do: []
  defp called({:action, _, _, _, _, {:variant, h, _key}}), do: [h]
  defp called({:action, _, _, _, _, h}), do: [h]

  defp called({:pipeline, _, _, _, steps}),
    do: for(%{helper: h} <- steps, h != nil, do: h)

  defp called({:creation, _, _, _, parts}), do: Enum.flat_map(creation_children(parts), &called/1)

  defp called(_node), do: []

  defp guard(%{"guard" => g}) when is_binary(g), do: g
  defp guard(_edge), do: nil

  # ---- The nodes ----

  defp classify(%{"kind" => kind}, _env, _own) when kind in ["initial", "final", "merge"],
    do: {String.to_atom(kind)}

  defp classify(%{"kind" => "return"} = n, _env, _own), do: {:end, line(n), nil}

  defp classify(%{"kind" => "update", "variables" => [_ | _] = vs} = n, _env, _own),
    do: {:update, line(n), Enum.join(vs, ", ")}

  defp classify(%{"kind" => "throw"} = n, _env, _own), do: {:throw, line(n), n["error"]}

  defp classify(%{"kind" => "receive"} = n, _env, _own), do: {:receive, line(n), nil}
  defp classify(%{"kind" => "send"} = n, _env, _own), do: {:send, line(n), nil}

  defp classify(%{"kind" => "decision"} = n, _env, _own) do
    case n["condition"] do
      c when is_binary(c) -> {:decision, line(n), c}
      _ -> {:decision, line(n), nil}
    end
  end

  # Reading a field that holds a bean (an injected collaborator) only
  # names whom the next action calls: no data flow of its own.
  # So is a field of a class that the output hides.
  defp classify(%{"kind" => kind} = n, env, _own) when kind in ["read", "write"] do
    dir = if kind == "read", do: :in, else: :out
    {text, type} = field(n["class"], n["field"], env)

    if hidden?(text(n["class"]), env) or (dir == :in and bean_class?(type, env)),
      do: {:skip},
      else: {:object, dir, text}
  end

  defp classify(%{"kind" => "create"} = n, env, own) do
    class = text(n["class"])
    shown = env.by_key[class]
    label = "new " <> simple(class)

    cond do
      (methods = anonymous_methods(class, env, own)) != [] ->
        anonymous(line(n), shown, methods)

      (call = constructor(n, label, env, own)) != nil ->
        call

      shown && Map.has_key?(env.numbers, shown.id) ->
        {:create, line(n), label}

      hidden?(class, env) ->
        fold(line(n), @hidden)

      true ->
        fold(line(n), label <> "()")
    end
  end

  defp classify(%{"kind" => "call", "dynamic" => call} = n, env, own) when is_binary(call) do
    if is_binary(n["method"]),
      do: n |> Map.delete("dynamic") |> classify(env, own) |> heuristic(),
      else: fold(line(n), "?." <> call <> "()")
  end

  defp classify(%{"kind" => "call", "lambda" => true} = n, env, own) do
    key = text(n["method"])
    body = env.by_key[key]

    if lambda_body?(body),
      do: lambda(line(n), body, env, own),
      else: called(n, key, body, env, own)
  end

  defp classify(%{"kind" => "call"} = n, env, own) do
    key = text(n["method"])
    called(n, key, env.by_key[key], env, own)
  end

  defp classify(n, _env, _own), do: {:fold, line(n), [], [], [], []}

  defp called(n, key, target, env, own) do
    case SdmapUml.Prepare.step(key, Map.get(env, :builders, %{})) do
      nil -> plain_call(n, key, target, env, own)
      prepared -> prepare(line(n), call_label(n, key, target, env), prepared)
    end
  end

  # A constructor of the application whose code causes something: a call
  # that opens it, as of any other method.
  defp constructor(%{"method" => key} = n, label, env, own) when is_binary(key) do
    with %SdmapSdk.Element{} = target <- env.by_key[key],
         effects when effects != {0, 0} <- leaving(target, env) do
      helper = helper(target, env, own)
      fold(line(n), label <> "()", [], helper, effects, ending(target, key, helper, env))
    else
      _ -> nil
    end
  end

  defp constructor(_node, _label, _env, _own), do: nil

  # The methods that an anonymous class of the application declares, as
  # chips (see `chip/3`): `new Runnable() { run() }` opens `run()` like a
  # lambda. They come from `anonymous_classes/1`, made once per output.
  defp anonymous_methods(class, env, own) do
    if own_code?(class, env) do
      for m <- env |> Map.get(:anonymous, %{}) |> Map.get(class, []),
          helper = helper(m, env, own),
          do: {method_name(m.key) <> "()", helper, leaving(m, env), nil}
    else
      []
    end
    |> Enum.sort()
  end

  defp anonymous(line, class, methods) do
    attributes = (class && class.attributes) || %{}
    base = List.first(Map.get(attributes, "interfaces", [])) || Map.get(attributes, "super")
    names = Enum.map_join(methods, ", ", &elem(&1, 0))
    label = "new " <> simple(base || "Object") <> " { " <> names <> " }"
    {:fold, line, [label], [], callback_steps({label, nil, {0, 0}, nil}, methods), []}
  end

  defp plain_call(n, key, target, env, own) do
    case target && accessor(target, env) do
      {dir, field} -> {:object, dir, field}
      _ -> dispatch(n["dispatch"] == true, n, target, key, env, own)
    end
  end

  # A lambda's body is a synthetic method; a method reference names any
  # other method.
  defp lambda_body?(body), do: body != nil and synthetic?(body)

  defp lambda(line, body, env, own) do
    helper = lambda_body(body, env, own)
    ends = if helper == nil, do: lambda_end(body)
    {:lambda, line, helper, leaving(body, env), ends}
  end

  # Why a lambda body of the application does not open.
  defp lambda_end(%SdmapSdk.Element{attributes: attributes}),
    do: if(is_map(Map.get(attributes, "control_flow")), do: "not opened", else: "no code")

  # The body of a lambda in a class of bean `own` or in a class that is
  # no bean, if it has a control flow: it opens even where it leaves the
  # application by a contract.
  defp lambda_body(%SdmapSdk.Element{attributes: attributes} = body, env, own) do
    cond do
      not is_map(Map.get(attributes, "control_flow")) -> nil
      own != nil and bean_of(body, env) == own -> body
      file = class_file(body, env) -> {:class, file, body}
      true -> nil
    end
  end

  defp lambda_body(_body, _env, _own), do: nil

  # The request a lambda's body makes, as "contract → handler", or nil.
  defp lambda_request(helper, env) do
    body =
      case helper do
        %SdmapSdk.Element{} = b -> b
        {:class, _file, b} -> b
        _ -> nil
      end

    with %SdmapSdk.Element{} <- body,
         %{} = requests <- Map.get(env, :requests),
         [{_i, links} | _] <-
           body |> SdmapUml.Requests.place(requests) |> Map.get(:calls) |> Enum.sort() do
      case request(nil, links, env) do
        {:request, _, label, _, _} -> label
        {:dispatch, _, label, _} -> label
      end
    else
      _ -> nil
    end
  end

  defp synthetic?(%SdmapSdk.Element{attributes: attributes}),
    do: "synthetic" in Map.get(attributes, "access", [])

  # An internal step of one call, with why the map ends there, if it does
  # (see `ending/4`).
  defp fold(line, label, reaches \\ [], helper \\ nil, effects \\ {0, 0}, ends \\ nil),
    do: {:fold, line, [label], reaches, [{label, helper, effects, ends}], []}

  defp heuristic({:fold, line, names, reaches, steps, prepared}) do
    names = Enum.map(names, &(&1 <> " (heuristic)"))
    steps = Enum.map(steps, fn {label, h, e, x} -> {label <> " (heuristic)", h, e, x} end)
    {:fold, line, names, reaches, steps, prepared}
  end

  defp heuristic(classified), do: classified

  # An internal step of one call that prepares a message: its label is
  # among the step's calls, not among its names.
  defp prepare(line, label, prepared),
    do: {:fold, line, [], [], [{label, nil, {0, 0}, nil}], [prepared]}

  # What a call of `target` opens, if it has a control flow and is no
  # boundary: a helper of bean `own` (a method of its class that is no
  # behaviour) as itself, a method of a class that is no bean as
  # `{:class, file, method}` (see `class_file/2`), a method of another
  # bean as `{:bean, file, method}` with the file of that bean. Any code of
  # the application opens this way, down to where it leaves by a contract.
  defp helper(%SdmapSdk.Element{type: "function", attributes: attributes} = target, env, own) do
    cond do
      not is_map(Map.get(attributes, "control_flow")) or boundary?(target, env) -> nil
      own != nil and bean_of(target, env) == own -> helper_of_bean(target, env)
      file = class_file(target, env) -> {:class, file, target}
      file = env |> Map.get(:files, %{}) |> Map.get(target.id) -> {:bean, file, target}
      true -> nil
    end
  end

  defp helper(_target, _env, _own), do: nil

  defp helper_of_bean(target, env),
    do: if(not MapSet.member?(env.behaviours, target.id), do: target)

  # Why the map ends at a call of code of the application (a class in one
  # of the map's own packages, see `root/1`) that opens nothing and is no
  # boundary: `unresolved` if the method's code is not in the map (such as
  # one declared in a library type, also an inherited one), `no code` if it has no control flow (an
  # abstract or native method), `not opened` if the page has no activity
  # for it. Nil where the call opens, where it is a boundary, and
  # for other calls of libraries and the JDK, where the map ends as
  # expected.
  defp ending(target, key, helper, env) do
    class = owner_key(target, env) || key |> String.split("#", parts: 2) |> hd()

    if helper == nil and own_code?(class, env), do: ending(target, env)
  end

  defp ending(target, env) do
    cond do
      target == nil or Map.has_key?(target.attributes, "inherited") -> "unresolved"
      boundary?(target, env) -> nil
      not is_map(Map.get(target.attributes, "control_flow")) -> "no code"
      true -> "not opened"
    end
  end

  # Whether a class lies in one of the map's own packages, by the root of
  # its package (so also for a package of one name).
  defp own_code?(class, env) do
    package = class |> String.split(".") |> Enum.drop(-1) |> Enum.join(".")
    package != "" and MapSet.member?(env.roots, root(package))
  end

  defp line(%{"line" => l}) when is_integer(l), do: l
  defp line(_node), do: nil

  defp text(s) when is_binary(s), do: s
  defp text(_other), do: ""

  # A plain getter or setter, as the field it reads or writes.
  defp accessor(%{type: "function", parent: parent, attributes: %{"property" => p}}, env)
       when is_binary(parent) do
    with %{"name" => field, "access" => access} when is_binary(field) <- p,
         dir when dir != nil <- %{"read" => :in, "write" => :out}[access] do
      class = env.by_id[parent]
      {text, _type} = field(class && class.key, field, env)
      {dir, text}
    else
      _ -> nil
    end
  end

  defp accessor(_element, _env), do: nil

  # "field : Type", with the type that the class declares, if known, and
  # that type.
  defp field(class_key, field, env) do
    field = text(field)
    class = env.by_key[text(class_key)]
    fields = (class && Map.get(class.attributes, "fields")) || []

    case Enum.find(fields, &(is_map(&1) and &1["name"] == field)) do
      %{"type" => type} when is_binary(type) -> {field <> " : " <> simple(type), type}
      _ -> {field, nil}
    end
  end

  defp bean_class?(type, env) do
    case type && env.by_key[type] do
      %{id: id} -> Map.has_key?(env.beans, env.numbers[id] || -1)
      _ -> false
    end
  end

  defp call(node, target, key, env, own) do
    line = line(node)

    case target && env.numbers[target.id] do
      nil ->
        helper = helper(target, env, own)

        fold(
          line,
          call_label(node, key, target, env),
          [],
          helper,
          leaving(target, env),
          ending(target, key, helper, env)
        )

      n ->
        shown_call(target, n, line, env, own)
    end
  end

  # A call of `target` on an object of `class` (a target of dispatch, see
  # `SdmapReach.Dispatch`): as any call, named after the object's bean or
  # class, so that a branch says on what it runs. On another bean it is
  # an action of that bean, also where the bean inherits the method from
  # a class that is no bean: that action opens the method's activity in
  # the class's file.
  defp call(node, target, key, env, own, class) do
    line = line(node)
    bean = class_bean(class, env)
    n = env.numbers[target.id]

    cond do
      bean == nil or bean == own or n == nil ->
        named_call(node, target, key, env, own, class)

      match?({:class, _, _}, helper = helper(target, env, own)) ->
        {:action, line, name_of(bean, env) <> "." <> target.name, n, leaving(target, env),
         with_variant(helper, target, class, env)}

      variant = with_variant(nil, target, class, env) ->
        {:action, line, name_of(bean, env) <> "." <> target.name, n, leaving(target, env),
         variant}

      true ->
        {:action, line, name_of(bean, env) <> "." <> target.name, n, leaving(target, env)}
    end
  end

  # An action of a method on an object of a class that runs it with other
  # targets opens the method's activity for that class.
  defp with_variant(helper, target, class, env) do
    case variant(target, class, env) do
      nil -> helper
      key -> {:variant, helper, key}
    end
  end

  defp named_call(node, target, key, env, own, class) do
    name =
      case class_bean(class, env) do
        nil -> SdmapReach.Dispatch.class_name(env.dispatch, class)
        bean -> name_of(bean, env)
      end

    case call(node, target, key, env, own) do
      {:action, l, _label, n, effects} ->
        {:action, l, name <> "." <> target.name, n, effects}

      {:fold, l, [_label], reaches, [{_, helper, effects, ends}], prepared} ->
        label = name <> "." <> (target.name |> String.split("(", parts: 2) |> hd()) <> "()"
        {:fold, l, [label], reaches, [{label, helper, effects, ends}], prepared}

      other ->
        other
    end
  end

  defp class_bean(%SdmapSdk.Element{id: id}, env) do
    case env.numbers[id] do
      nil -> nil
      n -> env.beans[n]
    end
  end

  # A dispatched call: a decision on the call with a branch for each
  # class of object it may be made on, calling the method that runs for
  # that class, and one for each lambda (see `SdmapReach.Dispatch.targets/5`).
  # A single target is called directly, named after its class, unless it
  # is the body of a lambda, which keeps its branch to say where it is. A
  # call that the map knows no target of is called like any other method,
  # with its effects and where it ends.
  defp dispatch(true, n, %SdmapSdk.Element{} = target, key, env, own) do
    case targets(target, n, env) do
      [] ->
        call(n, target, key, env, own)

      [{class, m}] when class != nil ->
        if class.id == m.parent,
          do: call(n, m, m.key, env, own),
          else: call(n, m, m.key, env, own, class)

      targets ->
        branches =
          for {class, m} <- targets,
              do:
                {branch_label(class, m, env), branch_node(n, class, m, env, own),
                 class && class.key}

        {:dispatch, line(n), call_label(n, key, target, env), branches}
    end
  end

  defp dispatch(_dispatch?, n, target, key, env, own) do
    case {n, call(n, target, key, env, own)} do
      {%{"indirect" => true}, {:fold, line, names, reaches, [{label, helper, effects, _}], p}} ->
        {:fold, line, names, reaches, [{label, helper, effects, "reflection"}], p}

      {_n, call} ->
        call
    end
  end

  defp targets(target, n, env) do
    case Map.get(env, :dispatch) do
      nil ->
        []

      index ->
        SdmapReach.Dispatch.targets(
          index,
          target,
          n,
          Map.get(env, :caller),
          Map.get(env, :this)
        )
    end
  end

  # A branch of a dispatched call: a call of the method on an object of
  # the class, or the body of a lambda that implements the called method,
  # as a lambda.
  defp branch_node(n, nil, method, env, own), do: lambda(line(n), method, env, own)

  defp branch_node(n, class, method, env, own),
    do: call(n, method, method.key, env, own, class)

  defp branch_label(nil, method, env), do: class_label(method, env)

  defp branch_label(class, _method, env),
    do: SdmapReach.Dispatch.class_name(env.dispatch, class)

  # The name of a method's class, as `SdmapReach.Dispatch.class_name/2` gives
  # it, for a lambda body with where it is.
  defp class_label(method, env) do
    class =
      case {Map.get(env, :dispatch), env.by_id[method.parent]} do
        {%{} = index, %SdmapSdk.Element{type: "unit"} = c} ->
          SdmapReach.Dispatch.class_name(index, c)

        _ ->
          simple(owner_key(method, env) || method.key)
      end

    SdmapUml.Sequence.alternative(method, class)
  end

  defp shown_call(target, n, line, env, own) do
    bean = bean_of(target, env)

    cond do
      bean != nil and bean != own ->
        {:action, line, name_of(bean, env) <> "." <> target.name, n, leaving(target, env)}

      MapSet.member?(env.behaviours, target.id) ->
        {:action, line, target.name, n, leaving(target, env)}

      bean != nil ->
        helper = helper(target, env, own)

        fold(
          line,
          target.name,
          reached(target.id, env, own),
          helper,
          leaving(target, env),
          ending(target, target.key, helper, env)
        )

      true ->
        helper = helper(target, env, own)

        fold(
          line,
          call_label(%{}, target.key, target, env),
          [],
          helper,
          leaving(target, env),
          ending(target, target.key, helper, env)
        )
    end
  end

  defp bean_of(%{type: "function", parent: parent}, env) when is_binary(parent) do
    case env.numbers[parent] do
      nil -> nil
      class -> env.beans[class]
    end
  end

  defp bean_of(_element, _env), do: nil

  defp name_of(number, env), do: env.by_id[env.ids[number]].name

  # "Class.method()" of the call `node` of a method that the map does not
  # show, "new Class()" of a constructor.
  defp call_label(node, key, target, env) do
    {class, method} =
      case String.split(key, "#", parts: 2) do
        [c, m] -> {c, m |> String.split("(", parts: 2) |> hd()}
        [c] -> {c, ""}
      end

    class = owner_key(target, env) || class

    cond do
      target == nil and hidden?(class, env) -> @hidden
      constructor?(node, target) -> "new " <> simple(class) <> "()"
      method == "" -> simple(class)
      true -> simple(class) <> "." <> method <> "()"
    end
  end

  defp constructor?(node, target),
    do:
      node["constructor"] == true or
        (target != nil and target.attributes["kind"] == "constructor")

  defp owner_key(%{parent: parent}, env) when is_binary(parent) do
    case env.by_id[parent] do
      nil -> nil
      class -> class.key
    end
  end

  defp owner_key(_target, _env), do: nil

  # A class that the output does not show, although it lies in a package
  # of the map's own code (under the same first two names as one of its
  # packages), was not analyzed into the map: its name stays out. Other
  # classes the map does not show are those of libraries and the JDK.
  defp hidden?(class, env) do
    class != "" and not Map.has_key?(env.by_key, class) and
      MapSet.member?(env.roots, root(class))
  end

  @doc false
  @spec root(String.t()) :: String.t()
  def root(key), do: key |> String.split(".") |> Enum.take(2) |> Enum.join(".")

  # The method name of a key `class#name(descriptor)`.
  defp method_name(key) do
    case String.split(key, "#", parts: 2) do
      [_class, method] -> method |> String.split("(", parts: 2) |> hd()
      _ -> ""
    end
  end

  # The simple name of a class: "java.util.Map$Entry" is "Map.Entry".
  defp simple(name) do
    name
    |> text()
    |> String.split(".")
    |> List.last()
    |> String.replace("$", ".")
  end

  # The beans and resources that a helper of bean `own` reaches: the beans
  # other than `own` that it and the helpers it calls call, and the
  # resources they link to, by name.
  defp reached(id, env, own) do
    walk([id], env, own, @reach_depth, MapSet.new([id]), [])
    |> Enum.uniq()
    |> Enum.sort()
    |> Enum.take(@max_names)
  end

  defp walk([], _env, _own, _depth, _seen, acc), do: acc
  defp walk(_ids, _env, _own, 0, _seen, acc), do: acc

  defp walk(ids, env, own, depth, seen, acc) do
    found =
      for id <- ids, call <- Map.get(env.calls, id, []) do
        case call do
          [n, _class, bean] when is_integer(n) and bean != own -> {:name, name_of(bean, env)}
          [n, _class, ^own] when is_integer(n) -> {:next, env.ids[n]}
          _ -> nil
        end
      end

    resources =
      for id <- ids,
          n = env.numbers[id],
          n != nil,
          ["out", other, _type, _h] <- Map.get(env.links, n, []),
          e = env.by_id[env.ids[other]],
          e.type in @resource_types,
          do: e.name

    next =
      for {:next, id} <- found,
          not MapSet.member?(seen, id),
          not MapSet.member?(env.behaviours, id),
          uniq: true,
          do: id

    names = for({:name, name} <- found, do: name) ++ resources
    walk(next, env, own, depth - 1, MapSet.union(seen, MapSet.new(next)), acc ++ names)
  end

  # ---- Pipelines ----

  # Replaces each chain of operators (the steps `chain` of the
  # specification) by one node at its first node, in several parts where a
  # call among the arguments has a node of its own (see
  # `Pipeline.parts/2`). The other nodes become returns, which `detach/1`
  # takes out of the flow, and the fields they read inputs of the block.
  # An outer chain stands for the ones in its arguments.
  defp pipelines(nodes, ins, raw_nodes, attributes, env, own) do
    raw = List.to_tuple(raw_nodes)

    drawn? =
      &(elem(raw, &1)["lambda"] != true and elem(nodes[&1], 0) in [:action, :dispatch, :request])

    parts =
      for chain <-
            attributes
            |> steps("chain")
            |> Enum.reverse()
            |> Enum.sort_by(&(-length(&1["nodes"]))),
          part <- Pipeline.parts(chain, drawn?),
          do: part

    {nodes, ins, _drawn} =
      Enum.reduce(parts, {nodes, ins, []}, fn %{"nodes" => all} = part, {nodes, ins, drawn} ->
        if drawn -- all == drawn do
          ins = read_inputs(part, raw, nodes, ins)
          {nodes, ins} = put_block(pipeline_node(part, raw, env, own), all, nodes, ins)
          {nodes, ins, all ++ drawn}
        else
          {nodes, ins, drawn}
        end
      end)

    {nodes, ins}
  end

  # ---- Creating objects ----

  # Replaces each part of the flow that creates an object (the steps
  # `creation` of the specification) by one `creation` node at its first
  # node: a step per attribute, holding the calls that compute its value as
  # the nodes they are anywhere else, so that they open the same way. The
  # other nodes become returns, and their inputs those of the block. An
  # outer step stands for the ones in it, unless it cannot be drawn.
  defp creations(nodes, ins, raw_nodes, attributes, env, own) do
    names = Map.get(attributes, "parameter_names", [])
    raw = List.to_tuple(raw_nodes)

    attributes
    |> steps("creation")
    |> Enum.reverse()
    |> Enum.sort_by(&(-length(&1["nodes"])))
    |> Enum.reduce({nodes, ins, []}, fn step, {nodes, ins, drawn} ->
      with [] <- drawn -- (drawn -- step["nodes"]),
           node when node != nil <- creation_node(step, nodes, raw, names, env, own) do
        ins = read_inputs(step, raw, nodes, ins)
        {nodes, ins} = put_block(node, step["nodes"], nodes, ins)
        {nodes, ins, step["nodes"] ++ drawn}
      else
        _ -> {nodes, ins, drawn}
      end
    end)
    |> then(fn {nodes, ins, _drawn} -> {nodes, ins} end)
  end

  # A field that a block reads is an input of it, unless it is the value of
  # an attribute, which names it.
  defp read_inputs(step, raw, nodes, ins) do
    given =
      for %{"node" => i, "argument" => k} <- all_parts(Map.get(step, "parts", [])),
          %{"field" => field} <- [raw |> elem(i) |> Map.get("from", []) |> Enum.at(k)],
          do: field

    for i <- step["nodes"],
        {:object, :in, text} <- [nodes[i]],
        %{"kind" => "read", "field" => field} <- [elem(raw, i)],
        field not in given,
        reduce: ins do
      ins -> Map.update(ins, i, [text], &(&1 ++ [text]))
    end
  end

  defp all_parts(parts),
    do: parts ++ for(%{"branches" => bs} <- parts, b <- bs, part <- b["parts"], do: part)

  # The block at its first node, the others returns, their inputs its.
  defp put_block(node, [first | rest] = all, nodes, ins) do
    moved = Enum.flat_map(all, &Map.get(ins, &1, []))
    nodes = nodes |> Map.put(first, node) |> skipped(rest)
    ins = Map.drop(ins, all)
    {nodes, if(moved == [], do: ins, else: Map.put(ins, first, moved))}
  end

  defp creation_node(%{"nodes" => all, "parts" => parts} = step, nodes, raw, names, env, own) do
    shared = for(%{"call" => i} <- parts, do: i) |> Enum.with_index() |> Map.new()
    ctx = %{nodes: nodes, raw: raw, names: names, env: env, own: own, shared: shared}
    heads = for %{"head" => d} <- parts, do: d
    taken? = Enum.any?(all -- heads, &(elem(nodes[&1], 0) in [:pipeline, :request, :loop]))
    parts = creation_parts(parts, ctx)

    if not taken? and Enum.all?(creation_children(parts), &(&1 != nil)) do
      line = Enum.find_value(all, &line(elem(raw, &1)))
      title = {step["type"] && simple(step["type"]), step["result"] && simple(step["result"])}
      {:creation, line, title, step["copy"] == true, parts}
    end
  end

  defp creation_parts(parts, ctx) do
    Enum.map(parts, fn
      %{"head" => d, "node" => i, "name" => name, "body" => items} ->
        {:loop, {name, "+="}, loop_header(elem(ctx.raw, d)["for_each"]),
         Enum.map(items, fn
           %{"call" => c} -> {:call, creation_child(c, ctx)}
           %{"decision" => t} = test -> {:test, condition(t, ctx), test["on"], test["back"]}
         end) ++ adder(i, ctx)}

      %{"node" => i, "name" => name} = set ->
        calls = Map.get(set, "calls", [])
        children = Enum.map(calls, &creation_child(&1, ctx))
        op = if set["adds"], do: "+=", else: "←"
        tail = if d = set["chosen_by"], do: (condition(d, ctx) || "…") <> " ? … : …"
        {value, computed} = creation_argument(elem(ctx.raw, i), set["argument"], calls, ctx)
        {:step, {name, op}, value, children, tail, creation_uses(calls, ctx) ++ computed}

      %{"call" => i} ->
        {:call, creation_child(i, ctx)}

      %{"decision" => d, "branches" => branches} ->
        {:guard, condition(d, ctx),
         for(%{"guard" => g, "parts" => ps} <- branches, do: {g, creation_parts(ps, ctx)})}
    end)
  end

  defp condition(d, ctx), do: elem(ctx.raw, d)["condition"]

  defp creation_argument(_node, nil, _calls, _ctx), do: {nil, []}

  defp creation_argument(node, k, calls, ctx) do
    value = node |> Map.get("from", []) |> List.wrap() |> Enum.at(k)
    {creation_value(value, calls, ctx), creation_computed(value, ctx)}
  end

  # The call that adds the element, last in the body of a loop, where it
  # has an activity to open.
  defp adder(i, ctx) do
    case creation_child(i, ctx) do
      nil -> []
      child -> [{:call, child}]
    end
  end

  defp creation_children(parts) do
    Enum.flat_map(parts, fn
      {:step, _, _, calls, _, _} -> calls
      {:call, child} -> [child]
      {:loop, _, _, items} -> for {:call, child} <- items, do: child
      {:guard, _, branches} -> Enum.flat_map(branches, &creation_children(elem(&1, 1)))
    end)
  end

  # A call in a block, as it is anywhere else; a plain getter too, which
  # elsewhere is data flow. Nil for what a block cannot show.
  defp creation_child(i, ctx) do
    n = elem(ctx.raw, i)

    node =
      case ctx.nodes[i] do
        {:object, _, _} ->
          dispatch(
            n["dispatch"] == true,
            n,
            ctx.env.by_key[n["method"]],
            n["method"],
            ctx.env,
            ctx.own
          )

        # A lambda that `callbacks/4` hung on the setter that gets it.
        {:skip} when is_map_key(n, "lambda") ->
          classify(n, ctx.env, ctx.own)

        node ->
          node
      end

    if elem(node, 0) in [:action, :fold, :create, :lambda], do: node
  end

  # Where a step's value comes from, where no call of the step computes
  # it all: a parameter, a constant, a field, an earlier call that feeds
  # several steps (by its number among them), computed or unknown.
  defp creation_value(%{"node" => j}, calls, ctx),
    do: if(j in calls, do: nil, else: creation_shared(j, ctx))

  defp creation_value(%{"one_of" => vs}, calls, ctx),
    do: vs |> Enum.map(&creation_value(&1, calls, ctx)) |> Enum.uniq() |> creation_one_of()

  defp creation_value(value, _calls, ctx), do: creation_text(value, ctx)

  defp creation_text(%{"parameter" => p}, ctx), do: Enum.at(ctx.names, p) || "parameter #{p + 1}"
  defp creation_text(%{"constant" => "…"}, _ctx), do: ~s("…")
  defp creation_text(%{"constant" => c}, _ctx), do: c
  defp creation_text(%{"this" => true}, _ctx), do: "this"
  defp creation_text(%{"field" => f, "of" => %{"this" => true}}, _ctx), do: f
  defp creation_text(%{"field" => f}, _ctx), do: "…." <> f
  defp creation_text(%{"computed" => _}, _ctx), do: "computed"

  defp creation_text(%{"static" => s}, _ctx) do
    [class | rest] = String.split(s, "#")
    Enum.join([simple(class) | rest], ".")
  end

  defp creation_text(_value, _ctx), do: "unknown"

  # Which calls of a step take the result of a call that feeds several
  # steps: `[position, k]`, -1 for the step itself.
  defp creation_uses(calls, ctx) do
    for {c, pos} <- Enum.with_index(calls),
        n = elem(ctx.raw, c),
        %{"node" => j} <- [n["on"] | List.wrap(n["from"])],
        k = ctx.shared[j],
        k != nil,
        uniq: true,
        do: [pos, k]
  end

  # The calls feeding several steps that a computed value of a step
  # takes: `[-1, k]`.
  defp creation_computed(%{"node" => _}, _ctx), do: []

  defp creation_computed(value, ctx) do
    for j <- refs(value), k = ctx.shared[j], k != nil, uniq: true, do: [-1, k]
  end

  # The nodes whose results a value is made of.
  defp refs(%{"node" => j}), do: [j]
  defp refs(%{"of" => value}), do: refs(value)
  defp refs(%{"computed" => values}), do: Enum.flat_map(values, &refs/1)
  defp refs(%{"one_of" => values}), do: Enum.flat_map(values, &refs/1)
  defp refs(_value), do: []

  defp creation_shared(j, ctx) do
    case Map.fetch(ctx.shared, j) do
      {:ok, k} -> [k]
      :error -> "unknown"
    end
  end

  defp creation_one_of([v]), do: v

  defp creation_one_of(vs),
    do: if(Enum.all?(vs, &is_binary/1), do: Enum.join(vs, " | "), else: "unknown")

  # ---- Loops over elements ----

  # The head of a loop over elements (a decision with `for_each`, see the
  # specification) is one `loop` node, "↻ for each Item i in items": the
  # other nodes of its step `iteration`, which only walk the elements,
  # leave the flow.
  # Its edges say "done" where the loop ends and nothing into the body.
  defp loops(nodes, raw_nodes, attributes) do
    heads =
      for {%{"kind" => "decision", "for_each" => %{} = each} = d, i} <- Enum.with_index(raw_nodes),
          into: %{},
          do: {i, {:loop, line(d), loop_header(each)}}

    walk = for step <- steps(attributes, "iteration"), i <- step["nodes"], do: i
    nodes |> skipped(walk) |> Map.merge(heads)
  end

  # What a layer needs to run and the source does not say (the steps
  # `mechanics` of the specification) leaves the flow.
  defp mechanics(nodes, attributes),
    do: skipped(nodes, for(step <- steps(attributes, "mechanics"), i <- step["nodes"], do: i))

  defp steps(attributes, kind),
    do: for(%{"kind" => ^kind} = step <- Map.get(attributes, "steps", []), do: step)

  defp skipped(nodes, numbers), do: Enum.reduce(numbers, nodes, &Map.put(&2, &1, {:skip}))

  # "↻ for each Item i in items", leaving out what the code does not name.
  defp loop_header(each) do
    element = if each["element"], do: each["element"] |> simple_type() |> String.replace("$", ".")

    ["↻ for each", element || "element", each["variable"], each["over"] && "in " <> each["over"]]
    |> Enum.reject(&is_nil/1)
    |> Enum.join(" ")
  end

  defp loop_guard({:loop, _, _}, "true"), do: nil
  defp loop_guard({:loop, _, _}, "false"), do: "done"
  defp loop_guard(_node, guard), do: guard

  # ---- Callbacks ----

  # A lambda that the method itself calls (`r.run()`, see
  # `SdmapUml.Lambdas.calls/1`) stands at the call, by its line, and leaves
  # the place where the code makes it. One that nothing is known to run
  # (`kept`) and that no step of a call gets is a step marked as possible;
  # one that nothing can run is a step that opens nothing.
  defp called_lambdas(nodes, raw_nodes, env, own) do
    calls = SdmapUml.Lambdas.calls(raw_nodes)
    got = calls |> Map.values() |> List.flatten()
    raw = List.to_tuple(raw_nodes)

    called =
      for {j, [i]} <- calls,
          lambda = elem(raw, i),
          elem(raw, j)["method"] == lambda["method"],
          lambda_body?(env.by_key[lambda["method"]]),
          into: nodes do
        {j, step(line(elem(raw, j)), chip(lambda, env, own))}
      end

    receivers = SdmapUml.Lambdas.receivers(raw_nodes)

    for {%{"kept" => true} = n, i} <- Enum.with_index(raw_nodes),
        nodes[i] != {:skip} and not match?({:fold, _, _, _, [_], []}, nodes[receivers[i]]),
        into: called do
      {i, step(line(n), made_chip(n, env, own))}
    end
    |> skipped(got)
  end

  defp step(line, {label, _, _, _} = step), do: {:fold, line, [label], [], [step], []}

  # A lambda by whether it runs. Nothing can run one that the method only
  # keeps and has no link to.
  defp made_chip(%{"kept" => true} = n, env, own) do
    {text, _helper, _effects, _ends} = chip = chip(n, env, own)
    if never?(n, env), do: {text, nil, {0, 0}, nil}, else: possible(chip)
  end

  defp made_chip(n, env, own), do: chip(n, env, own)

  defp never?(%{"kept" => true, "method" => key}, %{handed: handed, caller: caller} = env),
    do: is_map_key(env.by_key, key) and {caller.id, env.by_key[key].id} not in handed

  defp never?(_node, _env), do: false

  defp possible({text, helper, effects, ends}),
    do: {text <> " (possible)", helper, effects, ends}

  # A lambda or method reference passed to a call the map does not show
  # (`tx.execute(λ)`, `retry(λ)`, `future.thenApply(repo::save)`, see
  # `SdmapUml.Lambdas.receivers/1`) becomes a chip on that call, so that
  # it stands where it runs, not before: the call's internal step opens
  # the lambda's body or the method a reference names, as a step of its
  # own after the call where the call opens something itself or gets
  # several. The lambda node leaves the flow. A lambda whose body makes a
  # request stays a node, named after the request, and so does a dispatched
  # reference with several targets.
  defp callbacks(nodes, raw_nodes, env, own) do
    raw = List.to_tuple(raw_nodes)

    {attach, stay} =
      raw_nodes
      |> SdmapUml.Lambdas.receivers()
      |> Enum.split_with(fn {i, _j} -> attachable?(nodes[i], env) end)

    attach
    |> Enum.group_by(&elem(&1, 1), &elem(&1, 0))
    |> Enum.sort()
    |> Enum.reduce(nodes, fn {j, lambdas}, nodes -> attach(nodes, j, lambdas, raw, env, own) end)
    |> after_receivers(for {i, j} <- stay, next_to?(i, j, nodes, raw), do: {i, j})
  end

  defp attach(nodes, j, lambdas, raw, env, own) do
    case nodes[j] do
      {:fold, line, _calls, reaches, [{label, helper, effects, ends}], []} ->
        made = lambdas |> Enum.sort() |> Enum.map(&elem(raw, &1))
        label = callback_label(label, Enum.map(made, &elem(chip(&1, env, own), 0)))
        chips = Enum.map(made, &made_chip(&1, env, own))

        steps = callback_steps({label, helper, effects, ends}, chips)

        nodes
        |> skipped(lambdas)
        |> Map.put(j, {:fold, line, [label], reaches, steps, []})

      _ ->
        nodes
    end
  end

  # The methods of an object that a call hands to code outside the map
  # (the node's `handed`, see the specification): that code may run them,
  # so each is a step of its own behind the call, marked as possible,
  # that opens the method like the method a reference names.
  defp handed(nodes, raw_nodes, env, own) do
    for {%{"handed" => [_ | _] = keys}, j} <- Enum.with_index(raw_nodes),
        {:fold, line, names, reaches, steps, prepared} <- [nodes[j]],
        reduce: nodes do
      nodes ->
        chips =
          for key <- keys, target = env.by_key[key], target != nil do
            handed_chip(key, raw_nodes, env, own)
          end

        Map.put(nodes, j, {:fold, line, names, reaches, steps ++ chips, prepared})
    end
  end

  # Where the method goes on to what it intercepts (a step `proceed`), it
  # runs one of these methods: each a step behind the call that opens it.
  defp proceeding(nodes, attributes, %{aspects: %{} = index, caller: caller} = env, own) do
    {methods, count} = Map.get(index.intercepted, caller.id, {[], 0})
    # What intercepts the method has run already where the call goes on.
    env = %{env | aspects: nil}

    chips = for id <- methods, do: chip(%{"method" => env.by_id[id].key}, env, own)
    chips = if count > 1, do: Enum.map(chips, &possible/1), else: chips

    to =
      case chips do
        [] -> ""
        [{label, _, _, _}] when count == 1 -> " → " <> label
        _ -> " → #{count} methods"
      end

    more = count - length(chips)
    more = if more > 0, do: [{"… #{more} more methods", nil, {0, 0}, nil}], else: []

    for step <- steps(attributes, "proceed"),
        i <- step["nodes"],
        {:fold, line, names, reaches, steps, prepared} <- [nodes[i]],
        reduce: nodes,
        do: (nodes ->
               Map.put(
                 nodes,
                 i,
                 {:fold, line, Enum.map(names, &(&1 <> to)), reaches, steps ++ chips ++ more,
                  prepared}
               ))
  end

  defp proceeding(nodes, _attributes, _env, _own), do: nodes

  # One of several lambdas of the method that the call may run (without
  # `kept`) counts like a branch of the code.
  defp handed_chip(key, raw_nodes, env, own) do
    made = Enum.find(raw_nodes, &(&1["lambda"] == true and &1["method"] == key))
    chip = chip(made || %{"method" => key}, env, own)
    if made != nil and made["kept"] != true, do: chip, else: possible(chip)
  end

  # A lambda that stays a node (its body makes a request) moves behind
  # the call that gets it, when it is the only one: the two swap places
  # on their straight path.
  defp after_receivers(nodes, stay) do
    stay
    |> Enum.group_by(&elem(&1, 1), &elem(&1, 0))
    |> Enum.sort()
    |> Enum.reduce(nodes, fn
      {j, [i]}, nodes ->
        if receiver?(nodes[j]), do: %{nodes | i => nodes[j], j => nodes[i]}, else: nodes

      _, nodes ->
        nodes
    end)
  end

  defp receiver?(node), do: is_tuple(node) and elem(node, 0) in [:fold, :action]

  defp attachable?({:lambda, _, helper, _, _}, env), do: lambda_request(helper, env) == nil
  defp attachable?(node, _env), do: elem(node, 0) in [:action, :fold]

  # Whether only reads, other lambdas and nodes that left the flow stand
  # between lambda `i` and the call `j` that gets it.
  defp next_to?(i, j, nodes, raw) do
    Enum.all?((i + 1)..(j - 1)//1, fn k ->
      nodes[k] == {:skip} or match?(%{"kind" => "read"}, elem(raw, k)) or
        elem(raw, k)["lambda"] == true
    end)
  end

  # A lambda as `{"λ:12", body, effects, ends}`, a method reference as
  # `{"ItemRepository::save", method, effects, ends}` (or as its language
  # writes it, the node's `text`: `&Repo.save/1`), each with what opens
  # and why the map ends there, if it does.
  defp chip(%{"method" => key} = n, env, own) do
    target = env.by_key[key]

    if lambda_body?(target) do
      {:lambda, line, helper, effects, ends} = lambda(line(n), target, env, own)
      {"λ" <> if(line, do: ":#{line}", else: ""), helper, effects, ends}
    else
      %{helper: helper, effects: effects, ends: ends} = reference(n, key, target, env, own)
      {n["text"] || reference_text(key), helper, effects, ends}
    end
  end

  defp reference_text(key) do
    [class, _function] = String.split(key, "#", parts: 2)
    simple(class) <> "::" <> method_name(key)
  end

  # One step where the call opens nothing itself and gets one lambda,
  # else the call and then a step for each lambda.
  # A lambda that is only possible stays apart.
  defp callback_steps({label, nil, {fd, fa}, nil} = step, [{text, helper, {d, a}, ends} = chip]) do
    if String.ends_with?(text, " (possible)"),
      do: [step, chip],
      else: [{label, helper, {fd ||| d, fa ||| a}, ends}]
  end

  defp callback_steps(step, chips),
    do: [step | for({text, helper, effects, ends} <- chips, do: {text, helper, effects, ends})]

  # "TransactionTemplate.execute()" with the lambda of line 59 is
  # "TransactionTemplate.execute(λ:59)".
  defp callback_label(label, chips) do
    chip = Enum.join(chips, ", ")

    case Regex.run(~r/^([^(]*)\([^)]*\)(.*)$/s, label) do
      [_, name, rest] -> name <> "(" <> chip <> ")" <> rest
      nil -> label <> "(" <> chip <> ")"
    end
  end

  defp pipeline_node(chain, raw, env, own) do
    line = Enum.find_value(chain["nodes"], &line(elem(raw, &1)))
    type = shown_type(chain["type"])
    steps = Enum.map(chain["operators"], &pipeline_step(&1, raw, env, own))
    {:pipeline, line, Pipeline.header(chain, type), Pipeline.data(chain, type), steps}
  end

  defp pipeline_step(%{"node" => i} = operator, raw, env, own) do
    node = elem(raw, i)
    nodes = operator |> Map.get("nodes", []) |> Enum.map(&elem(raw, &1))

    {nodes, parts} =
      nodes
      |> Enum.map(&{&1, pipeline_arg(&1, operator["fails"] == true, env, own)})
      |> Kernel.++(handed_parts(node, nodes, Tuple.to_list(raw), env, own))
      |> Enum.unzip()

    # A step opens a function it is given rather than a call before it.
    opens =
      for {n, %{helper: h, ends: e} = p} <- Enum.zip(nodes, parts),
          h || e,
          do: {n["lambda"] != true, p}

    {_call?, opened} = Enum.min_by(opens, &elem(&1, 0), fn -> {false, %{}} end)
    type = shown_type(operator["type"])

    # A constant that the label names needs no chip.
    constants =
      if operator["limit"] || operator["error"],
        do: [],
        else: node |> Map.get("arguments", []) |> Enum.reject(&is_nil/1)

    %{
      label: Pipeline.label(operator) || method_name(text(node["method"])),
      chips: for(c <- constants, do: {"const", c}) ++ for(%{chip: c} <- parts, c != nil, do: c),
      note: parts |> Enum.map(& &1[:note]) |> Enum.reject(&(&1 in [nil, ""])) |> Enum.join("; "),
      style: Pipeline.style(operator),
      helper: opened[:helper],
      ends: opened[:ends],
      effects: step_effects(parts),
      receive: receive_text(operator["receives"], type),
      out: Pipeline.data(operator, type)
    }
  end

  # The code that the call of a step may run beyond what it gets, such as
  # what the list of `tasks.forEach(Runnable::run)` keeps (the node's
  # `handed`): named as possible like behind any other call, at most three. A
  # single one opens.
  defp handed_parts(node, given, raw_nodes, env, own) do
    chips =
      for key <- node["handed"] || [],
          env.by_key[key] != nil,
          not Enum.any?(given, &(&1["method"] == key)),
          do: handed_chip(key, raw_nodes, env, own)

    single? = match?([_], chips)

    for {{text, helper, effects, ends}, i} <- Enum.with_index(chips) do
      note = Enum.at([text, text, text, "…"], i)

      {%{},
       %{
         note: note,
         helper: if(single?, do: helper),
         effects: effects,
         ends: if(single?, do: ends)
       }}
    end
  end

  # What a step that calls and waits receives.
  defp receive_text(nil, _type), do: nil

  defp receive_text(count, type),
    do:
      "receive " <>
        if(count == "many", do: Pipeline.data(%{"elements" => count}, type), else: type)

  defp step_effects(parts) do
    Enum.reduce(parts, {0, 0}, fn p, {ds, as} ->
      {d, a} = Map.get(p, :effects, {0, 0})
      {ds ||| d, as ||| a}
    end)
  end

  # What an argument of a step shows: a lambda its line and what its body
  # calls, a method reference or a call of the application the method, a
  # creation the class.
  defp pipeline_arg(%{"kind" => "call", "method" => key} = n, _error?, env, own)
       when is_binary(key) do
    body = env.by_key[key]

    cond do
      never?(n, env) ->
        {label, helper, effects, ends} = made_chip(n, env, own)
        %{chip: {"lam", label}, note: "", helper: helper, ends: ends, effects: effects}

      n["lambda"] == true and lambda_body?(body) ->
        {:lambda, line, helper, effects, ends} = lambda(line(n), body, env, own)

        %{
          chip: {"lam", "λ" <> if(line, do: ":#{line}", else: "")},
          note:
            if(n["kept"], do: "#{body_calls(body, env)} (possible)", else: body_calls(body, env)),
          helper: helper,
          ends: ends,
          effects: effects
        }

      n["lambda"] == true or body != nil ->
        n |> reference(key, body, env, own) |> Map.put(:chip, {"ref", method_name(key) <> "()"})

      true ->
        %{}
    end
  end

  defp pipeline_arg(%{"kind" => "create", "class" => class}, error?, _env, _own),
    do: %{chip: {if(error?, do: "err", else: "ref"), simple(class)}}

  defp pipeline_arg(_node, _error?, _env, _own), do: %{}

  # What a reference to a method opens and causes. A dispatched one stands
  # for the methods that may run (see `targets/3`): a single one opens,
  # several are named and give their effects together.
  defp reference(n, key, body, env, own) do
    case n["dispatch"] == true and body != nil and targets(body, n, env) do
      [{_class, m}] ->
        reference(%{}, m.key, m, env, own)

      [_, _ | _] = targets ->
        effects = for {_class, m} <- targets, do: %{effects: leaving(m, env)}
        names = Enum.map_join(targets, ", ", fn {class, m} -> branch_label(class, m, env) end)
        %{note: names, helper: nil, ends: nil, effects: step_effects(effects)}

      _ ->
        helper = helper(body, env, own)

        %{
          note: ref_note(body, env, own) || body_calls(body, env),
          helper: helper,
          ends: if(n["indirect"], do: "reflection", else: ending(body, key, helper, env)),
          effects: leaving(body, env)
        }
    end
  end

  # A method reference to a method of another bean names it.
  defp ref_note(nil, _env, _own), do: nil

  defp ref_note(target, env, own) do
    case bean_of(target, env) do
      nil -> nil
      ^own -> nil
      bean -> name_of(bean, env) <> "." <> call_name(target.name)
    end
  end

  # A method's name as a call: `save(Item)` as it is, `save` as `save()`.
  defp call_name(name), do: if(String.contains?(name, "("), do: name, else: name <> "()")

  # The calls of code of the application in a lambda's body, at most three.
  defp body_calls(%SdmapSdk.Element{attributes: %{"control_flow" => %{"nodes" => nodes}}}, env)
       when is_list(nodes) do
    nodes
    |> Enum.filter(
      &(&1["kind"] == "call" and &1["lambda"] != true and is_binary(&1["method"]) and
          own_code?(&1["method"] |> String.split("#") |> hd(), env))
    )
    |> Enum.map(&call_label(&1, &1["method"], env.by_key[&1["method"]], env))
    |> Enum.uniq()
    |> Enum.take(3)
    |> Enum.join(", ")
  end

  defp body_calls(_body, _env), do: nil

  # A type of the map with every class in it by its simple name.
  defp shown_type(nil), do: nil
  defp shown_type(type), do: Regex.replace(~r/[\w$.]+/u, type, &simple/1)

  defp simple_type(nil), do: nil

  defp simple_type(t) do
    case String.split(t, "<", parts: 2) do
      [base, rest] -> simple(base) <> "<" <> rest
      [base] -> simple(base)
    end
  end

  # ---- Dispatch ----

  # Turns each dispatched call into a decision with one branch per method
  # it may reach, joined by a merge after them: new nodes after the last
  # one, the edges out of the call leaving the merge, and the new nodes in
  # every region the call is in.
  defp branch(nodes, edges, flow) do
    nodes
    |> Enum.filter(fn {_i, n} -> elem(n, 0) == :dispatch end)
    |> Enum.sort()
    |> Enum.reduce({nodes, edges, flow, %{}}, fn {i, {:dispatch, line, label, branches}},
                                                 {nodes, edges, flow, objects} ->
      first = (nodes |> Map.keys() |> Enum.max()) + 1
      merge = first + length(branches)
      numbered = Enum.with_index(branches, first)

      nodes =
        Enum.reduce(numbered, Map.put(nodes, i, {:decision, line, label}), fn {{_, n, _}, j},
                                                                              acc ->
          Map.put(acc, j, n)
        end)
        |> Map.put(merge, {:merge})

      edges =
        Enum.map(edges, fn
          {^i, t, g} -> {merge, t, g}
          edge -> edge
        end) ++
          Enum.flat_map(numbered, fn {{guard, _, _}, j} -> [{i, j, guard}, {j, merge, nil}] end)

      added = Enum.map(numbered, &elem(&1, 1)) ++ [merge]
      objects = for {{_, _, key}, j} <- numbered, key != nil, into: objects, do: {j, key}
      {nodes, edges, Map.update(flow, "regions", [], &add_to_regions(&1, i, added)), objects}
    end)
  end

  defp add_to_regions(regions, i, added) when is_list(regions),
    do: Enum.map(regions, &add_to_region(&1, i, added))

  defp add_to_regions(regions, _i, _added), do: regions

  defp add_to_region(%{"nodes" => nodes} = region, i, added) when is_list(nodes),
    do: if(i in nodes, do: %{region | "nodes" => nodes ++ added}, else: region)

  defp add_to_region(region, _i, _added), do: region

  # ---- Object nodes and returns ----

  # Takes object nodes and returns out of the control flow: an object node
  # becomes an input of the node after it or an output of the node before
  # it, if there is one, and a return passes its edge on to what follows.
  defp detach(graph) do
    removable =
      graph.nodes
      |> Enum.filter(fn {_i, n} -> elem(n, 0) in [:object, :skip] end)
      |> Enum.map(&elem(&1, 0))
      |> Enum.sort()

    graph = Enum.reduce(removable, graph, &attach(&2, &1))
    Enum.reduce(removable, graph, &bypass(&2, &1))
  end

  defp attach(graph, i) do
    case graph.nodes[i] do
      {:object, :in, text} -> place(graph, i, :ins, text, along(graph, i, :succ))
      {:object, :out, text} -> place(graph, i, :outs, text, along(graph, i, :pred))
      _ -> graph
    end
  end

  # Attaches an object node to node `to`, or keeps it as a node of its own.
  defp place(graph, i, side, text, to) do
    if to == nil do
      graph
    else
      graph
      |> Map.update!(side, &Map.update(&1, to, [text], fn list -> list ++ [text] end))
      |> Map.update!(:nodes, &Map.put(&1, i, {:detached}))
      |> Map.update!(:attached, &Map.put(&1, i, to))
    end
  end

  # The node that an object node at `i` belongs to: the only one after (or
  # before) it, past other object nodes and returns, if it can take data.
  defp along(graph, i, dir), do: along(graph, i, dir, map_size(graph.nodes))

  defp along(_graph, _i, _dir, 0), do: nil

  defp along(graph, i, dir, steps) do
    case neighbours(graph, i, dir) do
      [j] -> step(graph, j, dir, steps)
      _ -> nil
    end
  end

  defp step(graph, j, dir, steps) do
    case graph.nodes[j] do
      {:object, _, _} -> along(graph, j, dir, steps - 1)
      {:detached} -> along(graph, j, dir, steps - 1)
      {:skip} -> along(graph, j, dir, steps - 1)
      n -> if takes_data?(n, dir), do: j
    end
  end

  defp takes_data?(n, :succ), do: elem(n, 0) not in [:initial, :final, :merge]
  defp takes_data?(n, :pred), do: elem(n, 0) not in [:initial, :final, :merge, :decision]

  defp neighbours(graph, i, :succ), do: for({^i, t, _} <- graph.edges, uniq: true, do: t)
  defp neighbours(graph, i, :pred), do: for({f, ^i, _} <- graph.edges, uniq: true, do: f)

  # Removes node `i` unless it is still an object node of its own, and
  # links its predecessors to its successors, keeping their guards.
  defp bypass(graph, i) do
    case graph.nodes[i] do
      {:object, _dir, _text} ->
        graph

      _ ->
        ins = for {f, ^i, g} <- graph.edges, f != i, do: {f, g}
        outs = for {^i, t, _} <- graph.edges, t != i, do: t
        rest = for {f, t, _} = e <- graph.edges, f != i and t != i, do: e
        added = for {f, g} <- ins, t <- outs, f != t, do: {f, t, g}
        %{graph | nodes: Map.delete(graph.nodes, i), edges: Enum.uniq(rest ++ added)}
    end
  end

  # ---- Folding internal steps ----

  # Joins each chain of internal steps without a branch into its first
  # step. Returns the graph and, for each joined step, the step it is in.
  defp fold(graph) do
    preds = Enum.frequencies_by(graph.edges, &elem(&1, 1))
    succs = Enum.group_by(graph.edges, &elem(&1, 0), &elem(&1, 1))

    rep =
      graph.nodes
      |> Map.keys()
      |> Enum.sort()
      |> Enum.reduce(%{}, fn u, rep ->
        case {graph.nodes[u], Enum.uniq(Map.get(succs, u, []))} do
          {{:fold, _, _, _, _, _}, [v]} when v != u -> link(rep, u, v, graph.nodes[v], preds[v])
          _ -> rep
        end
      end)

    root = fn i -> root(rep, i, map_size(rep)) end

    nodes =
      rep
      |> Map.keys()
      |> Enum.group_by(root)
      |> Enum.sort()
      |> Enum.reduce(graph.nodes, fn {r, members}, nodes -> join(nodes, r, Enum.sort(members)) end)

    move = fn side ->
      side
      |> Enum.sort()
      |> Enum.reduce(%{}, fn {i, list}, acc -> Map.update(acc, root.(i), list, &(&1 ++ list)) end)
    end

    edges =
      for {f, t, g} <- graph.edges, root.(f) != root.(t), uniq: true, do: {root.(f), root.(t), g}

    {%{graph | nodes: nodes, edges: edges, ins: move.(graph.ins), outs: move.(graph.outs)}, root}
  end

  # Step `v` (with `preds` predecessors) joins the chain of step `u` before
  # it if it is an internal step that only `u` leads to.
  defp link(rep, u, v, {:fold, _, _, _, _, _}, 1) do
    if Map.has_key?(rep, v), do: rep, else: Map.put(rep, v, Map.get(rep, u, u))
  end

  defp link(rep, _u, _v, _node, _preds), do: rep

  # Joins the internal steps `members` into step `r`.
  defp join(nodes, r, members) do
    Enum.reduce(members, nodes, fn v, nodes ->
      {:fold, line, calls, reaches, steps, prepared} = nodes[r]
      {:fold, _, more_calls, more_reaches, more_steps, more_prepared} = nodes[v]

      nodes
      |> Map.put(
        r,
        {:fold, line, calls ++ more_calls, reaches ++ more_reaches, steps ++ more_steps,
         SdmapUml.Prepare.join(prepared, more_prepared)}
      )
      |> Map.delete(v)
    end)
  end

  defp root(_rep, i, 0), do: i

  defp root(rep, i, steps) do
    case Map.fetch(rep, i) do
      {:ok, r} -> root(rep, r, steps - 1)
      :error -> i
    end
  end

  # The node of the result that stands for node `i` of the method's flow
  # (or for the node an object node belongs to): itself, the step it was
  # folded into, or the first node after a return.
  defp resolve(i, original, rep, index),
    do: resolve(i, original, rep, index, map_size(original.nodes))

  defp resolve(_i, _original, _rep, _index, 0), do: nil

  defp resolve(i, original, rep, index, steps) do
    case index[rep.(i)] do
      nil ->
        case neighbours(original, i, :succ) do
          [j | _] -> resolve(j, original, rep, index, steps - 1)
          [] -> nil
        end

      n ->
        n
    end
  end

  defp regions(regions, at, env) when is_list(regions) do
    protected =
      for %{"nodes" => nodes, "handler" => handler} = r <- regions,
          is_list(nodes),
          h = at.(handler),
          h != nil,
          inside =
            nodes
            |> Enum.map(at)
            |> Enum.reject(&(&1 == nil or &1 == h))
            |> Enum.uniq()
            |> Enum.sort(),
          inside != [],
          uniq: true do
        {inside, h, exception(r["exception"], env)}
      end

    protected
    |> Enum.group_by(fn {inside, h, _} -> {h, inside} end, &elem(&1, 2))
    |> Enum.map(fn {{h, inside}, caught} -> [inside, h, caught(caught)] end)
    |> Enum.sort_by(fn [inside, h, caught] -> {h, caught, inside} end)
  end

  defp regions(_regions, _at, _env), do: []

  # The exceptions one handler catches in the same nodes, as a multi-catch
  # writes them; a handler of any exception catches the others too.
  defp caught(names) do
    names = names |> Enum.uniq() |> Enum.sort()
    if "any" in names, do: "any", else: Enum.join(names, " | ")
  end

  defp exception("any", _env), do: "any"

  defp exception(c, env) when is_binary(c),
    do: if(hidden?(c, env), do: @hidden, else: simple(c))

  defp exception(_other, _env), do: "any"

  defp params(list) when is_list(list), do: for(p <- list, is_binary(p), do: simple(p))
  defp params(_other), do: []

  defp result(r) when is_binary(r) and r != "void", do: simple(r)
  defp result(_other), do: nil

  defp node_json(i, graph, env) do
    ins = graph.ins |> Map.get(i, []) |> Enum.uniq()
    outs = graph.outs |> Map.get(i, []) |> Enum.uniq()
    shape_json(graph.nodes[i], ins, outs, env)
  end

  defp shape_json(node, ins, outs, env) do
    case node do
      {kind} ->
        [Atom.to_string(kind), nil, nil, nil, ins, outs, nil]

      {:decision, line, c} ->
        ["decision", line, c, nil, ins, outs, c == nil]

      {:loop, line, text} ->
        ["loop", line, text, nil, ins, outs, nil]

      {kind, line, text} when kind in [:create, :end, :update, :throw, :receive, :send] ->
        [kind_name(kind), line, text, nil, ins, outs, nil]

      {:action, line, label, n, effects} ->
        action_json(line, label, n, effects, ins, outs, env)

      {:object, dir, text} ->
        ["object", nil, text, nil, ins, outs, Atom.to_string(dir)]

      node ->
        calling_json(node, ins, outs, env)
    end
  end

  defp kind_name(:end), do: "return"
  defp kind_name(kind), do: Atom.to_string(kind)

  # An action of a bean on a method it inherits: its activity is in the
  # file of the method's class.
  defp calling_json({:action, line, label, n, effects, {:class, file, _method}}, ins, outs, env),
    do: ["action", line, label, n, ins, outs, [file, action_effects_json(effects, env)]]

  # An action that opens the activity of the method for the object's
  # class: its key as the third entry.
  defp calling_json({:action, line, label, n, effects, {:variant, helper, key}}, ins, outs, env) do
    [kind, line, label, n, ins, outs, [file, effects_json]] =
      case helper do
        nil -> action_json(line, label, n, effects, ins, outs, env)
        helper -> calling_json({:action, line, label, n, effects, helper}, ins, outs, env)
      end

    [kind, line, label, n, ins, outs, [file, effects_json, key]]
  end

  defp calling_json({:pipeline, line, header, intype, steps}, ins, outs, env) do
    effects =
      Enum.reduce(steps, {0, 0}, fn %{effects: {d, a}}, {ds, as} -> {ds ||| d, as ||| a} end)

    [
      "pipeline",
      line,
      header,
      nil,
      ins,
      outs,
      [
        intype,
        for(
          s <- steps,
          do: [
            s.label,
            Enum.map(s.chips, &Tuple.to_list/1),
            s.note,
            s.out,
            s.style,
            ref(s.helper, env),
            s.receive,
            effects_json(s.effects, env) | end_json(s.ends)
          ]
        ),
        effects_json(effects, env)
      ]
    ]
  end

  defp calling_json({:creation, line, {type, result}, copy?, parts}, ins, outs, env) do
    title = "Create " <> (type || "object") <> if(copy?, do: " (copy)", else: "")
    outs = if result, do: Enum.uniq(outs ++ [result]), else: outs
    ["creation", line, title, nil, ins, outs, creation_json(parts, env)]
  end

  defp calling_json({:request, line, label, n, effects}, ins, outs, env) do
    file = if n, do: file(n, env)
    # A request that carries messages shows them instead of its contract.
    shown = action_effects_json(effects, env)
    messages? = Enum.any?(shown, &match?([_, _, "message" | _], &1))

    effects_json =
      if messages?, do: Enum.reject(shown, &match?([_, _, "call" | _], &1)), else: shown

    ["action", line, label, n, ins, outs, [file, effects_json]]
  end

  defp calling_json({:lambda, line, helper, effects, ends}, ins, outs, env),
    do: [
      "lambda",
      line,
      lambda_request(helper, env),
      nil,
      ins,
      outs,
      [ref(helper, env), action_effects_json(effects, env) | end_json(ends)]
    ]

  defp calling_json({:fold, line, calls, reaches, steps, []}, ins, outs, env),
    do: ["internal", line, nil, nil, ins, outs, internal(calls, reaches, steps, env)]

  defp calling_json({:fold, line, calls, reaches, steps, prepared}, ins, outs, env) do
    outs = Enum.uniq(outs ++ SdmapUml.Prepare.results(prepared))
    label = SdmapUml.Prepare.label(prepared)
    ["prepare", line, label, nil, ins, outs, internal(calls, reaches, steps, env)]
  end

  # The parts of a block: `["step", attribute, value, calls, tail, uses,
  # op]`, op `←` or `+=` where it adds elements
  # (see `creation_uses/2` and `creation_computed/2`),
  # `["call", call]`, `["guard", condition, [[guard, parts], …]]` and
  # `["loop", attribute, op, head, items]` for a loop that adds to the
  # attribute, its body `["call", call]` and `["test", condition, on,
  # back]` (the guards on in the body and back to the head); a value is
  # text, `nil` where the step's calls give it, or `[k]` for the k-th call
  # that feeds several steps.
  defp creation_json(parts, env) do
    Enum.map(parts, fn
      {:step, {name, op}, value, calls, tail, uses} ->
        ["step", name, value, Enum.map(calls, &shape_json(&1, [], [], env)), tail, uses, op]

      {:call, child} ->
        ["call", shape_json(child, [], [], env)]

      {:loop, {name, op}, head, items} ->
        ["loop", name, op, head, Enum.map(items, &loop_item_json(&1, env))]

      {:guard, condition, branches} ->
        ["guard", condition, for({g, ps} <- branches, do: [g, creation_json(ps, env)])]
    end)
  end

  defp loop_item_json({:call, child}, env), do: ["call", shape_json(child, [], [], env)]
  defp loop_item_json({:test, condition, on, back}, _env), do: ["test", condition, on, back]

  defp action_json(line, label, n, effects, ins, outs, env) do
    file = if not boundary?(env.by_id[env.ids[n]], env), do: file(n, env)
    ["action", line, label, n, ins, outs, [file, action_effects_json(effects, env)]]
  end

  defp internal(calls, reaches, steps, env) do
    [
      calls |> Enum.uniq() |> Enum.take(@max_names),
      reaches |> Enum.uniq() |> Enum.sort() |> Enum.take(@max_names),
      for(
        {label, helper, effects, ends} <- steps,
        do: [label, ref(helper, env), effects_json(effects, env) | end_json(ends)]
      ),
      steps
      |> Enum.reduce({0, 0}, fn {_, _, {d, a}, _}, {ds, as} -> {ds ||| d, as ||| a} end)
      |> effects_json(env)
    ]
  end

  # Why the map ends at a call, as the last field of its step or lambda,
  # left out where it does not end.
  defp end_json(nil), do: []
  defp end_json(reason), do: [reason]

  # How a node names the activity it opens: by its key in the same file,
  # or as `[file, key]` in the file of a class.
  defp ref(nil, _env), do: nil

  defp ref({kind, file, element}, env) when kind in [:class, :bean],
    do: [file, key(element, env)]

  defp ref(%SdmapSdk.Element{} = element, env), do: key(element, env)

  # The file with the activity of method number `n`, if any.
  defp file(n, env), do: env |> Map.get(:files, %{}) |> Map.get(env.ids[n])
end
