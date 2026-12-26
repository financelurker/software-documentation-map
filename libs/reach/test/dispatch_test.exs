# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapReach.DispatchTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias SdmapReach.{CallTargets, Dispatch, Entries}
  alias SdmapSdk.{Element, Link}

  defp class(key, attributes \\ %{}, parent \\ nil) do
    name = key |> String.split(~r/[.$]/) |> List.last()
    Element.new("unit", "s", key, name: name, attributes: attributes, parent: parent)
  end

  defp method(class, name, attributes \\ %{}) do
    Element.new("function", "s", class.key <> "#" <> name <> "()V",
      name: name <> "()",
      parent: class.id,
      attributes: attributes
    )
  end

  # An interface Notifier.send() with Mail and Sms implementing it, an
  # abstract Base with send() that Night extends without its own, an
  # anonymous class that is no bean, and a lambda; Mail and Sms are beans.
  defp map do
    notifier = class("x.Notifier", %{"kind" => "interface"})
    implementing = %{"interfaces" => ["x.Notifier"]}
    mail = class("x.Mail", implementing)
    sms = class("x.Sms", implementing)
    base = class("x.Base", Map.put(implementing, "access", ["public", "abstract"]))
    night = class("x.Night", %{"super" => "x.Base"})
    anon = class("x.Svc$1", implementing)
    svc = class("x.Svc", %{"fields" => [%{"name" => "notifier", "type" => "x.Notifier"}]})

    send = method(notifier, "send", %{"access" => ["public", "abstract"]})
    impls = for c <- [mail, sms, base, anon], do: method(c, "send")
    lambda = method(svc, "lambda$run$0", %{"access" => ["private", "synthetic"]})

    run =
      method(svc, "run", %{
        "control_flow" => %{
          "nodes" => [
            %{"kind" => "read", "class" => "x.Svc", "field" => "notifier", "line" => 5},
            call_node()
          ]
        }
      })

    components =
      for c <- [mail, sms],
          do: Element.new("component", "s", "bean:" <> c.key, name: c.name <> "Bean")

    represents =
      for {b, c} <- Enum.zip(components, [mail, sms]), do: Link.new("represents", b.id, c.id)

    elements =
      [notifier, mail, sms, base, night, anon, svc, send, lambda, run | impls] ++ components

    %{
      elements: elements,
      links: represents,
      implementations: %{send.id => impls ++ [lambda]},
      send: send,
      run: run,
      svc: svc,
      notifier: notifier
    }
  end

  # A call of Notifier.send() on the field `notifier` of `this`.
  defp call_node do
    %{
      "kind" => "call",
      "method" => "x.Notifier#send()V",
      "dispatch" => true,
      "line" => 5,
      "on" => on_field("notifier")
    }
  end

  defp on_field(name), do: %{"field" => name, "of" => %{"this" => true}}

  defp flow(nodes), do: %{"control_flow" => %{"nodes" => nodes}}

  defp points(m, points), do: Link.new("injects", m.svc.id, m.notifier.id, %{"points" => points})

  defp targets(m, links \\ [], node \\ call_node()) do
    index = Dispatch.index(m.elements, m.links ++ links, m.implementations)

    for {class, method} <- Dispatch.targets(index, m.send, node, m.run),
        do: {class && class.key, method.key}
  end

  test "each class that may have objects runs its own method or the nearest inherited one" do
    assert targets(map()) == [
             {"x.Mail", "x.Mail#send()V"},
             {"x.Night", "x.Base#send()V"},
             {"x.Sms", "x.Sms#send()V"},
             {nil, "x.Svc#lambda$run$0()V"},
             {"x.Svc$1", "x.Svc$1#send()V"}
           ]
  end

  test "a field that gets beans injected narrows the classes to beans, without lambdas" do
    m = map()
    injects = Link.new("injects", m.svc.id, m.notifier.id)

    assert targets(m, [injects]) == [
             {"x.Mail", "x.Mail#send()V"},
             {"x.Sms", "x.Sms#send()V"}
           ]

    # Not on a field of the caller's class: nothing to narrow by.
    assert length(targets(m, [injects], Map.delete(call_node(), "on"))) == 5
    assert length(targets(m, [injects], %{call_node() | "on" => %{"parameter" => 0}})) == 5
    assert length(targets(m, [injects], %{call_node() | "on" => nil})) == 5
  end

  test "the beans of the injection point are the targets" do
    m = map()
    # Night is no component, the lambda is a bean made by a `@Bean` method.
    beans = ["x.Night", "x.Svc#lambda$run$0()V"]

    assert targets(m, [points(m, [%{"field" => "notifier", "beans" => beans}])]) == [
             {"x.Night", "x.Base#send()V"},
             {nil, "x.Svc#lambda$run$0()V"}
           ]

    # A point that does not name its beans narrows nothing, and neither
    # do beans that leave no target.
    assert length(targets(m, [points(m, [%{"field" => "notifier"}])])) == 5
    none = [%{"field" => "notifier", "beans" => ["x.Svc", "x.Other#run()V"]}]
    assert length(targets(m, [points(m, none)])) == 5
    # The point of another field does not count.
    assert length(targets(m, [points(m, [%{"field" => "other", "beans" => ["x.Mail"]}])])) == 2
  end

  test "a bean that represents an interface and a class runs the methods of the class" do
    m = map()

    # A repository whose bean also represents the class with the code of
    # its fragment; the class does not implement the repository.
    repository = class("x.Repository", %{"kind" => "interface", "interfaces" => ["x.Notifier"]})
    code = class("x.RepositoryImpl")
    send = method(code, "send")
    bean = Element.new("component", "s", "x.Repository", name: "Repository")
    represents = for c <- [repository, code], do: Link.new("represents", bean.id, c.id)

    m = %{
      m
      | elements: [repository, code, send, bean | m.elements],
        links: represents ++ m.links,
        implementations: Map.update!(m.implementations, m.send.id, &[send | &1])
    }

    target = {"x.RepositoryImpl", "x.RepositoryImpl#send()V"}

    # At an injection point, which names the bean by its interface.
    point = [%{"field" => "notifier", "beans" => ["x.Repository"]}]
    assert targets(m, [points(m, point)]) == [target]

    # Below a receiver, and where the field holds beans.
    assert targets(m, [], Map.put(call_node(), "receiver", "x.Repository")) == [target]

    assert targets(m, [Link.new("injects", m.svc.id, m.notifier.id)]) == [
             {"x.Mail", "x.Mail#send()V"},
             target,
             {"x.Sms", "x.Sms#send()V"}
           ]

    # Without the second link, the bean has no code: the point narrows
    # nothing, and the class is not among the targets.
    m = %{m | links: m.links -- [List.last(represents)]}
    assert target not in targets(m, [points(m, point)])
    assert targets(m, [], Map.put(call_node(), "receiver", "x.Repository")) == []
  end

  test "a method of a super class takes the points of the classes below it" do
    m = map()
    sub = class("x.SubSvc", %{"super" => "x.Svc"})
    low = class("x.LowSvc", %{"super" => "x.SubSvc"})

    point = fn c, bean ->
      %{"points" => [%{"field" => "notifier", "beans" => [bean]}]}
      |> then(&Link.new("injects", c.id, m.notifier.id, &1))
    end

    links = [point.(sub, "x.Mail"), point.(low, "x.Sms") | m.links]
    index = Dispatch.index([sub, low | m.elements], links, m.implementations)

    keys = fn this ->
      for {c, _} <- Dispatch.targets(index, m.send, call_node(), m.run, this), do: c.key
    end

    assert keys.(nil) == ["x.Mail", "x.Sms"]
    assert keys.(sub) == ["x.Mail"]
    assert keys.(low) == ["x.Sms"]
  end

  test "the object comes from a getter, an injected method or calls outside the map" do
    m = map()

    getter =
      method(m.svc, "getNotifier", %{"property" => %{"access" => "read", "name" => "notifier"}})

    lookup = method(m.svc, "create")
    on_this = fn key -> %{"kind" => "call", "this" => true, "method" => key} end

    outside = fn on, from ->
      %{
        "kind" => "call",
        "method" => "java.util.Map#get(Ljava/lang/Object;)Ljava/lang/Object;",
        "on" => on,
        "from" => from
      }
    end

    links = [
      points(m, [
        %{"field" => "notifier", "beans" => ["x.Mail"]},
        %{"method" => lookup.key, "beans" => ["x.Sms"]}
      ])
    ]

    keys = fn nodes, parameters, plain ->
      run = %{
        m.run
        | attributes:
            flow(nodes ++ [%{call_node() | "on" => %{"node" => 0}}])
            |> Map.put("parameters", parameters)
            |> put_in(["control_flow", "plain_parameters"], plain)
      }

      index = Dispatch.index([getter, lookup | m.elements], m.links ++ links, m.implementations)

      for {c, _} <-
            Dispatch.targets(
              index,
              m.send,
              List.last(nodes ++ [%{call_node() | "on" => %{"node" => 0}}]),
              run
            ),
          do: c && c.key
    end

    assert keys.([on_this.(getter.key)], [], []) == ["x.Mail"]
    assert keys.([on_this.(lookup.key)], [], []) == ["x.Sms"]
    # all.get(key): a key that holds no Notifier does not count ...
    get = outside.(on_field("notifier"), [%{"parameter" => 0}])
    assert keys.([get], ["java.lang.String"], [0]) == ["x.Mail"]
    assert keys.([outside.(on_field("notifier"), [%{"constant" => "…"}])], [], []) == ["x.Mail"]
    # ... one that may hold one leaves the object open.
    assert length(keys.([get], ["java.lang.Object"], [])) == 5
    assert length(keys.([get], ["x.Sms"], [])) == 5
    # The same for a key that a call gives.
    name = on_this.("java.lang.Object#toString()Ljava/lang/String;")
    get = outside.(on_field("notifier"), [%{"node" => 1}])
    assert keys.([get, Map.put(name, "plain_result", true)], [], []) == ["x.Mail"]
    assert length(keys.([get, Map.put(name, "from", [%{"parameter" => 0}])], [], [])) == 5
    # A call into the map that returns a Notifier is not followed.
    assert length(keys.([Map.delete(on_this.(getter.key), "this")], [], [])) == 5
  end

  test "one of several values counts only if all of them are known" do
    m = map()

    svc = %{
      m.svc
      | attributes: %{
          "fields" => for(n <- ["notifier", "spare"], do: %{"name" => n, "type" => "x.Notifier"})
        }
    }

    elements = [svc | Enum.reject(m.elements, &(&1.id == svc.id))]

    links = [
      points(m, [
        %{"field" => "notifier", "beans" => ["x.Mail"]},
        %{"field" => "spare", "beans" => ["x.Sms"]}
      ])
    ]

    keys = fn values ->
      index = Dispatch.index(elements, m.links ++ links, m.implementations)
      node = %{call_node() | "on" => %{"one_of" => values}}
      for {c, _} <- Dispatch.targets(index, m.send, node, m.run), do: c && c.key
    end

    assert keys.([on_field("notifier"), on_field("spare")]) == ["x.Mail", "x.Sms"]
    assert keys.([on_field("notifier"), %{"constant" => nil}]) == ["x.Mail"]
    assert length(keys.([on_field("notifier"), %{"parameter" => 0}])) == 5
  end

  test "a receiver narrows the classes to those below it, without lambdas" do
    received = Map.put(call_node(), "receiver", "x.Base")
    assert targets(map(), [], received) == [{"x.Night", "x.Base#send()V"}]
  end

  test "the type arguments of the field narrow the classes" do
    converter = class("x.Conv", %{"kind" => "interface"})

    to_int =
      class("x.ToInt", %{"interfaces" => ["x.Conv"], "generic_interfaces" => ["x.Conv<x.S, x.I>"]})

    to_str =
      class("x.ToStr", %{"interfaces" => ["x.Conv"], "generic_interfaces" => ["x.Conv<x.I, x.S>"]})

    open =
      class("x.Any", %{"interfaces" => ["x.Conv"], "generic_interfaces" => ["x.Conv<T, x.I>"]})

    user =
      class("x.User", %{
        "fields" => [%{"name" => "c", "type" => "x.Conv", "generic_type" => "x.Conv<x.S, x.I>"}]
      })

    convert = method(converter, "convert", %{"access" => ["public", "abstract"]})
    impls = for c <- [to_int, to_str, open], do: method(c, "convert")
    call = %{"kind" => "call", "method" => convert.key, "dispatch" => true, "on" => on_field("c")}
    caller = method(user, "go", flow([call]))

    index =
      Dispatch.index(
        [converter, to_int, to_str, open, user, convert, caller | impls],
        [],
        %{convert.id => impls}
      )

    assert for({c, _} <- Dispatch.targets(index, convert, call, caller), do: c.key) ==
             ["x.Any", "x.ToInt"]
  end

  test "a call on a lambda that the caller creates itself runs that lambda" do
    m = map()

    created = %{
      "kind" => "call",
      "lambda" => true,
      "method" => "x.Svc#lambda$run$0()V",
      "line" => 4
    }

    call = %{call_node() | "on" => %{"node" => 0}}
    run = %{m.run | attributes: flow([created, call])}
    index = Dispatch.index(m.elements, m.links, m.implementations)

    assert [{nil, %{key: "x.Svc#lambda$run$0()V"}}] = Dispatch.targets(index, m.send, call, run)

    # The same call on a field: the lambda is no target of its own.
    fed = %{m.run | attributes: flow([created, call_node()])}
    injects = Link.new("injects", m.svc.id, m.notifier.id)
    index = Dispatch.index(m.elements, [injects | m.links], m.implementations)
    assert length(Dispatch.targets(index, m.send, call_node(), fed)) == 2
  end

  test "in a lambda's body, the field read where the lambda is created narrows the call" do
    m = map()

    svc = %{
      m.svc
      | attributes: %{
          "fields" => [
            %{
              "name" => "all",
              "type" => "java.util.Map",
              "generic_type" => "java.util.Map<java.lang.String, x.Notifier>"
            }
          ]
        }
    }

    # Optional.ofNullable(all.get(key)).map(n -> n.send()) in run(), line 4.
    creator =
      method(svc, "pick", %{
        "control_flow" => %{
          "nodes" => [
            %{"kind" => "read", "class" => "x.Svc", "field" => "all", "line" => 4},
            %{"kind" => "call", "method" => "java.util.Map#get()V", "line" => 4},
            %{
              "kind" => "call",
              "lambda" => true,
              "method" => "x.Svc#lambda$pick$0()V",
              "line" => 4
            }
          ]
        }
      })

    in_body = %{call_node() | "on" => %{"parameter" => 0}}

    body =
      method(svc, "lambda$pick$0", %{
        "access" => ["private", "synthetic"],
        "parameters" => ["x.Notifier"],
        "control_flow" => %{"nodes" => [in_body]}
      })

    elements = [svc, creator, body | Enum.reject(m.elements, &(&1.id == svc.id))]
    injects = Link.new("injects", svc.id, m.notifier.id)
    index = Dispatch.index(elements, [injects | m.links], m.implementations)

    assert for({c, _} <- Dispatch.targets(index, m.send, in_body, body), do: c.key) ==
             ["x.Mail", "x.Sms"]

    # Without the injection, the field holds any Notifier, the lambda too.
    index = Dispatch.index(elements, m.links, m.implementations)
    assert length(Dispatch.targets(index, m.send, in_body, body)) == 5
  end

  test "in a lambda's body, a parameter is what the lambda receives" do
    m = map()
    [mail, sms] = for name <- ~w(Mail Sms), do: "x.#{name}"
    lambda = "x.Svc#lambda$both$0()V"

    # What `n.send()` runs for the second parameter of a lambda.
    second = fn receives ->
      creating = %{"kind" => "call", "lambda" => true, "method" => lambda}

      nodes = [
        %{"kind" => "create", "class" => mail},
        %{"kind" => "create", "class" => sms},
        Map.merge(creating, receives),
        %{
          "kind" => "call",
          "method" => "java.util.List#each()V",
          "on" => %{"node" => 0},
          "from" => [%{"node" => 2}]
        },
        %{"kind" => "create", "class" => "java.util.List", "objects" => [%{"node" => 1}]}
      ]

      in_body = %{call_node() | "on" => %{"parameter" => 1}}

      body =
        method(m.svc, "lambda$both$0", %{
          "access" => ["private", "static", "synthetic"],
          "parameters" => ["x.Notifier", "x.Notifier"],
          "control_flow" => %{"nodes" => [in_body]}
        })

      elements = [method(m.svc, "both", flow(nodes)), body | m.elements]
      index = Dispatch.index(elements, m.links, m.implementations)
      for {c, _} <- Dispatch.targets(index, m.send, in_body, body), do: c && c.key
    end

    assert second.(%{"receives" => [%{"node" => 0}, %{"node" => 1}]}) == [sms]
    # A container with these objects stands for them.
    assert second.(%{"receives" => [nil, %{"node" => 4}]}) == [sms]
    # Not what the call is made on, which is for the first parameter.
    assert length(second.(%{"receives" => [%{"node" => 0}, nil]})) > 1
    assert length(second.(%{})) > 1
  end

  # Svc with the fields `all` (a list of Notifier) and `notifier`, a
  # method `each` with the given nodes, and the beans at the two fields.
  defp handing(nodes) do
    m = map()

    list = %{
      "name" => "all",
      "type" => "java.util.List",
      "generic_type" => "java.util.List<x.Notifier>"
    }

    fields = [list | m.svc.attributes["fields"]]
    svc = %{m.svc | attributes: %{"fields" => fields}}
    each = method(svc, "each", flow(nodes))

    points = [
      %{"field" => "all", "beans" => ["x.Mail"]},
      %{"field" => "notifier", "beans" => ["x.Sms"]}
    ]

    %{
      m
      | elements: [svc, each | Enum.reject(m.elements, &(&1.id == svc.id))],
        links: [points(m, points) | m.links],
        run: each,
        svc: svc
    }
  end

  defp body(m, name, access, node) do
    method(m.svc, name, %{
      "access" => ["private", "synthetic" | access],
      "parameters" => ["x.Notifier", "x.Notifier"],
      "control_flow" => %{"nodes" => [node]}
    })
  end

  test "in a lambda's body, a parameter is what the lambda captures or what its call is made on" do
    lambda = %{"kind" => "call", "lambda" => true, "method" => "x.Svc#lambda$each$0()V"}
    for_each = %{"kind" => "call", "method" => "java.util.List#forEach()V"}

    # all.forEach(n -> n.send()), with `notifier` captured in a static body.
    m =
      handing([
        Map.put(lambda, "from", [on_field("notifier")]),
        Map.merge(for_each, %{"from" => [%{"node" => 0}], "on" => on_field("all")})
      ])

    targets = fn m, body, node ->
      index = Dispatch.index([body | m.elements], m.links, m.implementations)
      for {c, _} <- Dispatch.targets(index, m.send, node, body), do: c.key
    end

    captured = %{call_node() | "on" => %{"parameter" => 0}}
    assert targets.(m, body(m, "lambda$each$0", ["static"], captured), captured) == ["x.Sms"]

    element = %{call_node() | "on" => %{"parameter" => 1}}
    assert targets.(m, body(m, "lambda$each$0", ["static"], element), element) == ["x.Mail"]

    # A body that is no static method gets `this` first, which is no parameter.
    m =
      handing([
        Map.put(lambda, "from", [%{"this" => true}, on_field("notifier")]),
        Map.merge(for_each, %{"from" => [%{"node" => 0}], "on" => on_field("all")})
      ])

    assert targets.(m, body(m, "lambda$each$0", [], captured), captured) == ["x.Sms"]
    assert targets.(m, body(m, "lambda$each$0", [], element), element) == ["x.Mail"]
  end

  test "a reference to a method of the object runs on what the call that gets it is made on" do
    # all.forEach(Notifier::send)
    reference = %{
      "kind" => "call",
      "lambda" => true,
      "dispatch" => true,
      "method" => "x.Notifier#send()V"
    }

    for_each = %{
      "kind" => "call",
      "method" => "java.util.List#forEach()V",
      "from" => [%{"node" => 0}],
      "on" => on_field("all")
    }

    m = handing([reference, for_each])
    assert targets(m, [], reference) == [{"x.Mail", "x.Mail#send()V"}]

    # notifier::send is bound to the field.
    bound = Map.put(reference, "on", on_field("notifier"))
    assert targets(handing([bound, for_each]), [], bound) == [{"x.Sms", "x.Sms#send()V"}]

    # A call that is made on nothing known tells nothing.
    m = handing([reference, Map.delete(for_each, "on")])
    assert length(targets(m, [], reference)) == 5
  end

  test "in the injection app, a call runs the beans that Spring puts at its field" do
    {elements, links} = SdmapReach.TestHelper.injection_app()
    index = Dispatch.index(elements, links, Dispatch.implementations(elements, links))
    by_key = Map.new(elements, &{&1.key, &1})
    short = &String.replace_prefix(&1, "io.sdmap.injection.", "")
    run = Enum.find(elements, &String.starts_with?(&1.key, "io.sdmap.injection.Client#run("))

    actual =
      for %{"kind" => "call", "dispatch" => true, "method" => key} = node <-
            run.attributes["control_flow"]["nodes"],
          target = by_key[key],
          target != nil do
        names = for {c, m} <- Dispatch.targets(index, target, node, run), do: short.((c || m).key)
        {key |> short.() |> String.split("(") |> hd(), names}
      end

    both = ["MailNotifier", "SmsNotifier"]
    stores = ["FileStore", "MemoryStore"]

    assert actual == [
             # notifier: the primary bean; mail: the qualified one; the field
             # of the super class; the `@Lookup` method fresh().
             {"Notifier#send", ["SmsNotifier"]},
             {"Notifier#send", ["MailNotifier"]},
             {"Notifier#send", ["SmsNotifier"]},
             {"Client#fresh", ["Client"]},
             {"Notifier#send", ["SmsNotifier"]},
             # The loop over the list of all, then the parameter: any Notifier.
             {"Notifier#send", both},
             {"Notifier#send", both ++ ["TestNotifier"]},
             # memory: the bean of that name; the getter of the field that
             # the super class's constructor gets the file store for; the
             # map and the provider: every bean of the type.
             {"Store#save", ["MemoryStore"]},
             {"Base#getStore", ["Client"]},
             {"Store#save", ["FileStore"]},
             {"Store#save", stores},
             {"Store#save", stores},
             # By type arguments; made by a FactoryBean and by `@Bean` methods:
             # a class, a lambda, and one whose class the code does not show.
             {"Handler#handle", ["OrderHandler"]},
             {"Gateway#call", ["HttpGateway"]},
             {"Clock#now", ["SystemClock"]},
             {"Greeter#greet", ["Made#lambda$greeter$0()Ljava/lang/String;"]},
             {"Codec#encode",
              [
                "Codec#lambda$of$0(Lio/sdmap/injection/Clock;Ljava/lang/String;)Ljava/lang/String;"
              ]},
             # The decorator in front of the generated mapper.
             {"Mapper#map", ["MapperDecorator"]}
           ]
  end

  test "an implements link makes a class a subtype where its attributes do not say so" do
    api = class("x.Api", %{"kind" => "interface"})
    impl = class("x.Impl")
    run = method(api, "run", %{"access" => ["public", "abstract"]})
    impl_run = method(impl, "run")
    links = [Link.new("implements", impl_run.id, run.id)]
    index = Dispatch.index([api, impl, run, impl_run], links, %{run.id => [impl_run]})
    call = %{"kind" => "call", "method" => run.key, "dispatch" => true}

    assert [{%{key: "x.Impl"}, %{key: "x.Impl#run()V"}}] = Dispatch.targets(index, run, call, nil)
  end

  # Classes A and B implement Port.run(); App.make() returns `returned`,
  # its private field `port` is written `written`, and App.go() calls run()
  # on `on`. Node 1 of each flow makes an A, node 2 a B.
  defp made(on, options) do
    port = class("x.Port", %{"kind" => "interface"})
    [a, b] = for n <- ["A", "B"], do: class("x." <> n, %{"interfaces" => ["x.Port"]})
    run = method(port, "run", %{"access" => ["public", "abstract"]})
    impls = for c <- [a, b], do: method(c, "run")

    field = %{
      "name" => "port",
      "type" => "x.Port",
      "access" => options[:access] || ["private"],
      "annotations" => options[:annotations] || []
    }

    field =
      Map.merge(
        field,
        Map.new(Keyword.take(options, [:objects]), fn {_, v} -> {"objects", v} end)
      )

    app = class("x.App", %{"fields" => [field]})
    creates = for c <- [a, b], do: %{"kind" => "create", "class" => c.key}

    code = fn name, nodes ->
      attributes = flow([%{"kind" => "initial"} | creates] ++ nodes)
      method(app, name, put_in(attributes["control_flow"]["truncated"], name == options[:cut]))
    end

    writes =
      for value <- List.wrap(options[:written]),
          do: %{"kind" => "write", "class" => "x.App", "field" => "port", "value" => value}

    make = code.("make", [%{"kind" => "return", "value" => options[:returned]}])
    call = %{"kind" => "call", "method" => run.key, "dispatch" => true, "on" => on}
    make_call = Map.merge(%{"kind" => "call", "method" => make.key}, options[:call] || %{})
    go = code.("go", [make_call, call])
    elements = [port, a, b, app, run, make, code.("<init>", writes), go | impls]
    index = Dispatch.index(elements, [], %{run.id => impls})

    for {class, _method} <- Dispatch.targets(index, run, call, go), do: class.key
  end

  @made_a %{"node" => 1}
  @made_b %{"node" => 2}
  @result %{"node" => 3}

  test "a call on an object made in sight runs the method of its class" do
    assert made(@made_a, []) == ["x.A"]
    assert made(%{"one_of" => [@made_a, %{"constant" => "null"}]}, []) == ["x.A"]
    assert made(%{"one_of" => [@made_a, @made_b]}, []) == ["x.A", "x.B"]
    assert made(%{"one_of" => [@made_a, %{"parameter" => 0}]}, []) == ["x.A", "x.B"]
    # `flag ? new A() : all[0]`
    element = %{"computed" => [%{"constant" => "0"}, %{"parameter" => 0}]}
    assert made(%{"one_of" => [@made_a, element]}, []) == ["x.A", "x.B"]
  end

  test "a call on what a method returns runs for the classes it makes" do
    assert made(@result, returned: @made_b) == ["x.B"]
    assert made(@result, returned: %{"parameter" => 0}) == ["x.A", "x.B"]
    assert made(@result, returned: @made_b, cut: "make") == ["x.A", "x.B"]
    # A method that returns only what it returns itself.
    assert made(@result, returned: @result) == ["x.A", "x.B"]
  end

  test "a call on a field runs for the classes that the code writes to it" do
    on = on_field("port")
    both = ["x.A", "x.B"]
    assert made(on, written: @made_a) == ["x.A"]
    assert made(on, written: @made_a, access: ["final"]) == ["x.A"]
    assert made(on, written: [@made_a, @made_b]) == both
    assert made(on, written: [@made_a, %{"parameter" => 0}]) == both
    assert made(on, []) == both
    # Code outside the map, a framework or code that is not shown may write.
    assert made(on, written: @made_a, access: ["protected"]) == both
    assert made(on, written: @made_a, annotations: ["x.Inject"]) == both
    assert made(on, written: @made_a, cut: "go") == both
  end

  test "a field set from itself holds what its own classes give in turn" do
    # `state = state.next()`: A gives a B, B an A or itself, C a C.
    next = fn values -> states(values, %{"node" => 1}) end
    a = %{"class" => "x.A"}
    b = %{"class" => "x.B"}
    c = %{"class" => "x.C"}
    this = %{"this" => true}

    assert next.(%{"A" => b, "B" => a, "C" => c}) == ["x.A", "x.B"]
    assert next.(%{"A" => b, "B" => this, "C" => c}) == ["x.A", "x.B"]
    assert next.(%{"A" => b, "B" => c, "C" => this}) == ["x.A", "x.B", "x.C"]
    assert next.(%{"A" => this, "B" => a, "C" => c}) == ["x.A"]
    # What the map does not show may be any.
    assert next.(%{"A" => %{"parameter" => 0}, "B" => a, "C" => c}) == ["x.A", "x.B", "x.C"]
    assert next.(%{"A" => b, "B" => nil, "C" => c}) == ["x.A", "x.B", "x.C"]
  end

  test "a chain of states is followed once for each class" do
    names = for i <- 1..60, do: "S#{String.pad_leading("#{i}", 4, "0")}"

    returned =
      for {name, to} <- Enum.zip(names, tl(names) ++ ["S0001"]),
          into: %{},
          do: {name, %{"class" => "x." <> to}}

    first = %{"class" => "x.S0001"}
    assert states(returned, first) == Enum.map(names, &("x." <> &1))
  end

  # The classes that `state.run()` runs for, where the constructor sets the
  # field `state` to `first` and next() of each class returns `returned`.
  defp states(returned, first) do
    port = class("x.Port", %{"kind" => "interface"})
    abstract = %{"access" => ["public", "abstract"]}
    [run, next] = for n <- ["run", "next"], do: method(port, n, abstract)
    classes = for {n, _} <- returned, do: class("x." <> n, %{"interfaces" => ["x.Port"]})

    nexts =
      for {c, {_, value}} <- Enum.zip(classes, returned),
          do: method(c, "next", flow([%{"kind" => "return", "value" => value}]))

    runs = for c <- classes, do: method(c, "run")
    state = %{"name" => "state", "type" => "x.Port", "access" => ["private"], "annotations" => []}
    app = class("x.App", %{"fields" => [state]})
    write = &%{"kind" => "write", "class" => "x.App", "field" => "state", "value" => &1}
    call = &%{"kind" => "call", "method" => &1.key, "dispatch" => true, "on" => on_field("state")}

    create = %{"kind" => "create", "class" => "x.A"}
    init = method(app, "<init>", flow([%{"kind" => "initial"}, create, write.(first)]))
    go = method(app, "go", flow([call.(run), call.(next), write.(%{"node" => 1})]))
    elements = [port, run, next, app, init, go] ++ classes ++ nexts ++ runs
    index = Dispatch.index(elements, [], %{run.id => runs, next.id => nexts})

    for {class, _method} <- Dispatch.targets(index, run, call.(run), go), do: class.key
  end

  test "a call on what a field is known to hold runs for those classes" do
    both = ["x.A", "x.B"]
    static = %{"static" => "x.App#port"}
    assert made(static, objects: ["x.A"], access: ["static"]) == ["x.A"]
    assert made(static, objects: both, access: ["static"]) == both
    # A class outside the map, a type with classes below it, no such field.
    assert made(static, objects: ["y.C"], access: ["static"]) == both
    assert made(static, access: ["static"]) == both
    assert made(%{"static" => "x.App#none"}, objects: ["x.A"]) == both

    # A collection in a private field, and one taken from it by a call.
    assert made(on_field("port"), objects: ["x.A"]) == ["x.A"]
    assert made(@result, call: %{"objects" => [static]}, objects: ["x.B"]) == ["x.B"]
  end

  test "a call on a parameter that a method only hands back runs for what it gets" do
    passed = &made(@result, returned: %{"parameter" => 0}, call: %{"from" => [&1]})
    assert passed.(@made_a) == ["x.A"]
    assert passed.(%{"one_of" => [@made_a, @made_b]}) == ["x.A", "x.B"]
    assert passed.(nil) == ["x.A", "x.B"]
  end

  # Classes A and B implement Port.run(); `method` of App, with `options`
  # as its attributes, calls run() on `on`; App.go() has `nodes`, where node
  # 1 makes an A and node 2 a B.
  defp handed(method, on, options, nodes) do
    port = class("x.Port", %{"kind" => "interface"})
    [a, b] = for n <- ["A", "B"], do: class("x." <> n, %{"interfaces" => ["x.Port"]})
    run = method(port, "run", %{"access" => ["public", "abstract"]})
    impls = for c <- [a, b], do: method(c, "run")
    field = %{"name" => "port", "type" => "x.Port", "access" => ["private"], "annotations" => []}
    app = class("x.App", %{"fields" => [field]})
    write = %{"kind" => "write", "class" => "x.App", "field" => "port"}
    call = %{"kind" => "call", "method" => run.key, "dispatch" => true, "on" => on}

    code = &flow([%{"kind" => "initial"} | &1])
    body = code.([Map.put(write, "value", %{"parameter" => 0}), call])
    callee = method(app, method, Map.merge(body, Map.new(options)))
    callee = %{callee | key: "x.App##{method}(Lx/Port;)V"}
    creates = for c <- [a, b], do: %{"kind" => "create", "class" => c.key}
    go = method(app, "go", code.(creates ++ nodes.(callee.key) ++ [call]))
    elements = [port, a, b, app, run, callee, go | impls]
    bean = Element.new("component", "app", "app")
    beans = if options[:bean], do: [Link.new("represents", bean.id, app.id)], else: []
    links = [Link.new("calls", go.id, callee.id) | beans]
    index = Dispatch.index([bean | elements], links, %{run.id => impls})
    caller = if method == "unused", do: go, else: callee

    for {class, _method} <- Dispatch.targets(index, run, call, caller), do: class.key
  end

  defp pass(key, value), do: %{"kind" => "call", "method" => key, "from" => [value]}

  test "a parameter of a private method is what all its callers pass" do
    on = %{"parameter" => 0}
    private = [{"access", ["private"]}]
    both = ["x.A", "x.B"]
    first = &[pass(&1, @made_a)]

    assert handed("take", on, private, first) == ["x.A"]
    assert handed("take", on, private, &[pass(&1, @made_a), pass(&1, @made_b)]) == both
    assert handed("take", on, private, &[pass(&1, @made_a), pass(&1, nil)]) == both
    # Others may call it, a framework or what the method is handed to.
    assert handed("take", on, [], first) == both
    assert handed("take", on, [{"annotations", ["x.Hook"]} | private], first) == both

    reference = &%{"kind" => "call", "lambda" => true, "method" => &1}
    assert handed("take", on, private, &[pass(&1, @made_a), reference.(&1)]) == both
    # A caller whose flow does not show the call.
    assert handed("take", on, private, fn _ -> [] end) == both
  end

  test "a field that a constructor fills is what the code creates the object with" do
    on = on_field("port")
    constructor = [{"kind", "constructor"}]
    create = &[%{"kind" => "create", "class" => "x.App", "method" => &1, "from" => [@made_b]}]

    assert handed("<init>", on, constructor, create) == ["x.B"]
    # A framework creates a bean, and may pass it something else.
    assert handed("<init>", on, [{:bean, true} | constructor], create) == ["x.A", "x.B"]
  end

  test "what a call takes out of a collection is the object that the analyzer names" do
    taken = fn objects ->
      call = Map.merge(%{"kind" => "call", "method" => "x.Other#next()Lx/Port;"}, objects)
      handed("unused", %{"node" => 3}, [], fn _ -> [call] end)
    end

    assert taken.(%{"objects" => [@made_a]}) == ["x.A"]
    assert taken.(%{"objects" => [@made_a, @made_b]}) == ["x.A", "x.B"]
    assert taken.(%{"objects" => [@made_a, %{"parameter" => 0}]}) == ["x.A", "x.B"]
    assert taken.(%{}) == ["x.A", "x.B"]
  end

  test "a call that the map knows no code for has no targets" do
    m = map()
    index = Dispatch.index(m.elements, [], %{})
    assert Dispatch.targets(index, m.send, call_node(), m.run) == []
  end

  test "a nested class is named after the classes it is in" do
    outer = class("x.Outer")
    inner = class("x.Outer$Inner", %{}, outer.id)
    index = Dispatch.index([outer, inner], [], %{})
    assert Dispatch.class_name(index, inner) == "Outer.Inner"
    assert Dispatch.class_name(index, outer) == "Outer"
  end

  # Report.render() calls header() on `this` (and on another Report, a
  # parameter); AuditReport extends Report and overrides header().
  defp report_map do
    report = class("x.Report")
    audit = class("x.AuditReport", %{"super" => "x.Report"})
    header = method(report, "header")
    audit_header = method(audit, "header")
    call = %{"kind" => "call", "method" => header.key, "dispatch" => true}

    render =
      method(report, "render", %{
        "control_flow" => %{"nodes" => [Map.put(call, "this", true), call]}
      })

    elements = [report, audit, header, audit_header, render]
    index = Dispatch.index(elements, [], %{header.id => [header, audit_header]})
    %{index: index, header: header, render: render, call: call, audit: audit}
  end

  test "a call on this runs the method of the object's class" do
    r = report_map()
    on_this = Map.put(r.call, "this", true)

    keys = fn node, this ->
      for {c, m} <- Dispatch.targets(r.index, r.header, node, r.render, this),
          do: {c.key, m.key}
    end

    both = [{"x.AuditReport", "x.AuditReport#header()V"}, {"x.Report", "x.Report#header()V"}]
    assert keys.(on_this, nil) == both
    assert keys.(on_this, r.audit) == [{"x.AuditReport", "x.AuditReport#header()V"}]
    # A call on another object of the class may reach both.
    assert keys.(r.call, r.audit) == both
  end

  test "a method that inherits into a class with other targets has a variant for it" do
    r = report_map()
    assert Dispatch.variants(r.index) == %{r.render.id => [r.audit]}
  end

  test "a call on this in a method that is entered on several beans reaches each for sure" do
    base = class("x.Base", %{"access" => ["abstract"]})
    [first, second] = for name <- ["x.First", "x.Second"], do: class(name, %{"super" => "x.Base"})
    handle = method(base, "handle", %{"access" => ["abstract"]})
    [first_handle, second_handle] = for c <- [first, second], do: method(c, "handle")
    call = %{"kind" => "call", "method" => handle.key, "dispatch" => true, "this" => true}
    on = method(base, "on", %{"control_flow" => %{"nodes" => [call]}})
    channel = Element.new("channel", "s", "events")
    elements = [base, first, second, handle, first_handle, second_handle, on, channel]
    entry = fn type, beans -> Link.new(type, on.id, channel.id, beans) end

    certain = fn links ->
      index = Dispatch.index(elements, links, %{handle.id => [first_handle, second_handle]})
      Dispatch.certain(index, links)
    end

    both = %{"beans" => ["x.First", "x.Second"]}
    ids = Enum.sort([first_handle.id, second_handle.id])
    assert certain.([entry.("listens", both)]) == %{{on.id, handle.id} => ids}

    # Only the beans that every entry names.
    assert certain.([entry.("listens", both), entry.("handles", %{"beans" => ["x.Second"]})]) ==
             %{{on.id, handle.id} => [second_handle.id]}

    # Nothing where an entry names no beans, or where code calls the
    # method too: directly, or by dispatch to what it implements.
    assert certain.([entry.("listens", %{})]) == %{}
    assert certain.([entry.("listens", both), entry.("exposes", %{})]) == %{}
    assert certain.([entry.("listens", both), Link.new("calls", first_handle.id, on.id)]) == %{}

    above = method(class("x.Listener", %{"kind" => "interface"}), "on")
    dispatched = Link.new("calls", first_handle.id, above.id, %{"dispatch" => true})
    impls = %{above.id => [on], handle.id => [first_handle, second_handle]}
    index = Dispatch.index([above | elements], [], impls)
    assert Dispatch.certain(index, [entry.("listens", both)]) == %{{on.id, handle.id} => ids}
    assert Dispatch.certain(index, [entry.("listens", both), dispatched]) == %{}
  end

  # Base.on() calls step() on `this`, which calls handle() on `this`, a
  # method of the class of each object.
  defp entered(more \\ []) do
    base = class("x.Base", %{"access" => ["abstract"]})
    beans = for name <- ["x.First", "x.Second"], do: class(name, %{"super" => "x.Base"})
    handle = method(base, "handle", %{"access" => ["abstract"]})
    [first, second] = handles = for c <- beans, do: method(c, "handle", flow([]))
    this = %{"kind" => "call", "this" => true}
    dispatched = Map.merge(this, %{"method" => handle.key, "dispatch" => true})
    step = method(base, "step", flow([dispatched]))
    on = method(base, "on", flow([Map.put(this, "method", step.key) | more]))

    links = [
      Link.new("calls", on.id, step.id),
      Link.new("calls", step.id, handle.id, %{"dispatch" => true}),
      Link.new("overrides", first.id, handle.id),
      Link.new("overrides", second.id, handle.id)
    ]

    %{elements: [base, handle, step, on] ++ beans ++ handles, links: links, on: on}
    |> Map.merge(%{step: step, handle: handle, first: first})
  end

  test "an entry that names its beans names the calls that serve it" do
    m = entered()

    entry = fn m, attributes ->
      link = Link.new("exposes", m.on.id, "endpoint", attributes)
      links = [link | m.links]
      [link | rest] = Entries.calls(m.elements, links, CallTargets.find(m.elements, links))
      assert rest == m.links
      link.attributes
    end

    first = %{"beans" => ["x.First"]}
    ids = Enum.sort([m.handle.id, m.first.id])
    assert entry.(m, first) == Map.put(first, "calls", %{m.step.id => ids})

    # Nothing to say where all objects are named, or none; what an analyzer
    # says stays.
    for a <- [%{}, %{"beans" => ["x.First", "x.Second"]}, Map.put(first, "calls", %{})],
        do: assert(entry.(m, a) == a)

    # step() runs on another object too: a list would leave out its calls.
    other = %{"kind" => "call", "method" => m.step.key, "receiver" => "x.Second"}
    assert entry.(entered([other]), first) == first
  end

  test "what a method's dispatched calls reach is what their places reach together" do
    m = map()
    keys = fn ids -> m.elements |> Enum.filter(&(&1.id in ids)) |> Enum.map(& &1.key) end

    reached = fn run, links ->
      elements = Enum.map(m.elements, &if(&1.id == run.id, do: run, else: &1))
      index = Dispatch.index(elements, m.links ++ links, m.implementations)
      Dispatch.reached(index, elements)
    end

    mail = points(m, [%{"field" => "notifier", "beans" => ["x.Mail"]}])
    assert %{} = found = reached.(m.run, [mail])
    assert Map.keys(found) == [{m.run.id, m.send.id}]
    assert keys.(found[{m.run.id, m.send.id}]) == ["x.Mail#send()V"]
    assert found[{m.run.id, m.send.id}] == Enum.sort(found[{m.run.id, m.send.id}])

    # A second place, on no field: the call reaches what both reach.
    other = %{call_node() | "on" => nil, "line" => 9}

    both = %{
      m.run
      | attributes: flow([hd(m.run.attributes["control_flow"]["nodes"]), call_node(), other])
    }

    assert length(reached.(both, [mail])[{m.run.id, m.send.id}]) == 5

    # Not known: a truncated control flow, no node that makes the call, a
    # place without targets (a method that the map has no code for).
    cut = put_in(m.run.attributes["control_flow"]["truncated"], true).run
    assert reached.(cut, [mail]) == %{}
    assert reached.(%{m.run | attributes: flow([])}, [mail]) == %{}

    index = Dispatch.index(m.elements, m.links, %{})
    assert Dispatch.reached(index, m.elements) == %{}
  end

  test "a call is followed to what it reaches, and to methods without code as before" do
    call = Link.new("calls", "from", "api", %{"dispatch" => true})
    code? = &(&1 in ["impl", "other", "sub"])

    # Not dispatched: the called method alone.
    assert Dispatch.followed(Link.new("calls", "from", "api"), ["impl"], ["impl"], code?) == [
             "api"
           ]

    # Dispatched, nothing known: the method and all below it.
    assert Dispatch.followed(call, nil, ["impl", "other"], code?) == ["api", "impl", "other"]
    # Known: of the methods with code only those reached; the called
    # method and a method below it that have no code stay.
    assert Dispatch.followed(call, ["impl"], ["impl", "other", "proxy"], code?) ==
             ["impl", "api", "proxy"]

    # A called method with code that is not reached is not followed.
    concrete = Link.new("calls", "from", "impl", %{"dispatch" => true})
    assert Dispatch.followed(concrete, ["sub"], ["sub"], code?) == ["sub"]
    assert Dispatch.followed(concrete, ["impl", "sub"], ["sub"], code?) == ["impl", "sub"]
  end

  property "the targets do not depend on the order of elements and links" do
    m = map()
    injects = Link.new("injects", m.svc.id, m.notifier.id)
    expected = targets(m, [injects])

    check all(
            elements <- shuffled(m.elements),
            links <- shuffled([injects | m.links])
          ) do
      index = Dispatch.index(elements, links, m.implementations)

      assert for(
               {c, x} <- Dispatch.targets(index, m.send, call_node(), m.run),
               do: {c.key, x.key}
             ) ==
               expected
    end
  end

  # The list in an order that StreamData chooses (and shrinks).
  defp shuffled(list) do
    StreamData.integer()
    |> StreamData.list_of(length: length(list))
    |> StreamData.map(fn keys ->
      list |> Enum.zip(keys) |> Enum.sort_by(&elem(&1, 1)) |> Enum.map(&elem(&1, 0))
    end)
  end
end
