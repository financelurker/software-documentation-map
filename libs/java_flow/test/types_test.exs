# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaFlow.TypesTest do
  use ExUnit.Case, async: true

  alias SdmapJavaFlow.{Classes, Types}
  alias SdmapSdk.Element

  defp class(name, attributes),
    do: %Element{
      id: name,
      type: "unit",
      key: name,
      name: name,
      source: "app",
      attributes: Map.merge(%{"kind" => "class", "super" => "java.lang.Object"}, attributes)
    }

  defp types(classes, methods \\ []), do: classes |> Classes.index(methods) |> Types.new()

  test "super types, sub-types and whether all are known" do
    types =
      types([
        class("a.Api", %{"kind" => "interface", "interfaces" => ["java.io.Closeable"]}),
        class("a.Base", %{"interfaces" => ["a.Api"]}),
        class("a.Impl", %{"super" => "a.Base", "access" => ["final"]}),
        class("a.Other", %{"super" => "lib.Unknown"})
      ])

    assert %{complete: true, subtypes: [], final: true, supertypes: supertypes} =
             Types.get(types, "a.Impl")

    assert supertypes ==
             ~w(a.Api a.Base a.Impl java.io.Closeable java.lang.AutoCloseable java.lang.Object)

    assert %{interface: true, subtypes: ["a.Base", "a.Impl"]} = Types.get(types, "a.Api")
    assert %{complete: false} = Types.get(types, "a.Other")
    assert %{subtypes: nil, complete: true, annotations: []} = Types.get(types, "java.util.List")
    assert Types.get(types, "lib.Unknown") == nil
  end

  test "annotations with the inherited ones, and methods" do
    inherited = %{"type" => "java.lang.annotation.Inherited", "values" => %{}}
    a = fn type -> %{"type" => type, "values" => %{}} end

    method = %Element{
      id: "m",
      type: "function",
      key: "a.Impl#run(I)V",
      name: "run",
      parent: "a.Impl",
      source: "app",
      attributes: %{"parameters" => ["int"]}
    }

    types =
      types(
        [
          class("a.Yes", %{"kind" => "annotation", "annotations" => [inherited]}),
          class("a.No", %{"kind" => "annotation"}),
          class("a.Base", %{"annotations" => [a.("a.Yes"), a.("a.No"), a.("lib.X"), a.("a.Own")]}),
          class("a.Impl", %{"super" => "a.Base", "annotations" => [a.("a.Own")]})
        ],
        [method]
      )

    assert %{annotations: annotations, methods: [{"run", ["int"]}]} = Types.get(types, "a.Impl")

    assert annotations == [
             a.("a.Own"),
             Map.put(a.("a.Yes"), "inherited", true),
             Map.put(a.("lib.X"), "inherited", "unknown")
           ]
  end

  test "a class inherits the nearest methods with code, each once" do
    top = class("a.Top", %{})
    base = class("a.Base", %{"super" => "a.Top"})
    api = class("a.Api", %{"kind" => "interface"})
    sub = class("a.Sub", %{"super" => "a.Base", "interfaces" => ["a.Api"]})

    methods =
      for {class, name, access} <- [
            {top, "above", "public"},
            {top, "again", "public"},
            {top, "hidden", "private"},
            {top, "<init>", "public"},
            {base, "again", "public"},
            {base, "own", "public"},
            {base, "todo", "abstract"},
            {base, "util", "static"},
            {api, "again", "public"},
            {api, "todo", "public"},
            {api, "more", "public"},
            {sub, "own", "public"}
          ] do
        key = "#{class.key}##{name}()V"
        a = %{"access" => [access]}

        %Element{
          id: key,
          type: "function",
          key: key,
          name: name,
          parent: class.id,
          attributes: a,
          source: "s"
        }
      end

    java = Classes.index([top, base, api, sub], methods)

    assert for(m <- Classes.inherited(java, sub), do: m.key) ==
             ["a.Api#more()V", "a.Base#again()V", "a.Top#above()V"]
  end
end
