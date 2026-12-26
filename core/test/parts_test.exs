# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCore.PartsTest do
  use ExUnit.Case, async: true

  import SdmapCore.TestHelper

  alias SdmapCore.Snapshot

  @moduletag :tmp_dir

  @plugins [SdmapCore.Test.PartsConnector]
  @parts [["web", %{"p.Web" => "p.Web"}], ["Core.x", %{"p.Core" => ""}]]

  defp config(dir, options, more \\ %{}) do
    shop = Map.merge(%{"id" => "shop", "type" => "parts", "mode" => "refreshed"}, more)

    # "shop-x" sorts between "shop" and its parts.
    other = %{
      "id" => "shop-x",
      "type" => "fake",
      "mode" => "refreshed",
      "options" => %{"items" => %{"q.X" => ""}}
    }

    write_config(dir, %{"sources" => [other, Map.put(shop, "options", options)]})
  end

  defp entries(dir) do
    {:ok, manifest} = Snapshot.read_manifest(Path.join(dir, "snapshot"))
    manifest["sources"]
  end

  defp ids(dir), do: Enum.map(entries(dir), & &1["id"])

  defp acquire(config, now \\ now()),
    do: SdmapCore.acquire(config, plugins() ++ @plugins, now: now)

  defp build(config), do: SdmapCore.build(config, plugins() ++ @plugins)

  test "parts are entries of the snapshot and sources of the map", %{tmp_dir: dir} do
    config = config(dir, %{"parts" => @parts})
    assert {:ok, report} = acquire(config)
    assert report.sources == %{"shop" => :acquired, "shop-x" => :acquired}
    assert [%{code: :part_missing, location: %{"source" => "shop"}}] = report.diagnostics
    assert ids(dir) == ["shop", "shop-x", "shop/Core.x", "shop/web"]
    assert Enum.map(entries(dir), & &1["type"]) == ["parts", "fake", "fake", "fake"]

    assert {:ok, %{map: map}} = build(config)
    assert Enum.map(map["sources"], & &1["id"]) == ids(dir)

    assert for(%{"type" => "unit"} = e <- map["elements"], do: {e["source"], e["key"]})
           |> Enum.sort() == [
             {"shop", "pom"},
             {"shop-x", "q.X"},
             {"shop/Core.x", "p.Core"},
             {"shop/web", "p.Web"}
           ]
  end

  test "the order in which a connector returns the parts does not matter", %{tmp_dir: dir} do
    config = config(dir, %{"parts" => @parts})
    {:ok, _} = acquire(config)
    {:ok, first} = build(config)
    out = tree(Path.join(dir, "out"))

    config = config(dir, %{"parts" => Enum.reverse(@parts)})
    {:ok, _} = acquire(config)
    {:ok, second} = build(config)
    assert second.map == first.map
    assert tree(Path.join(dir, "out")) == out
  end

  test "analyzers share the map of several sources, and nothing of it stays", %{tmp_dir: dir} do
    config = config(dir, %{"parts" => @parts})
    {:ok, _} = acquire(config)
    test = self()
    shared = fn -> :persistent_term.get({SdmapCore.Build, :view, test}, nil) end

    seen = fn
      {:analyzer, "fake", :started} -> send(test, {:shared, shared.()})
      _ -> :ok
    end

    {:ok, _} = SdmapCore.build(config, plugins() ++ @plugins, progress: seen, cache: false)
    assert_received {:shared, %{elements: _, links: _}}
    assert shared.() == nil

    abort = fn
      {:analyzer, "fake", {:done, _}} -> throw(:abort)
      _ -> :ok
    end

    options = [progress: abort, cache: false]
    assert catch_throw(SdmapCore.build(config, plugins() ++ @plugins, options)) == :abort
    assert shared.() == nil
  end

  test "a source keeps or replaces its parts together", %{tmp_dir: dir} do
    {:ok, _} = acquire(config(dir, %{"parts" => @parts}))
    before = entries(dir)
    later = fn -> ~U[2027-01-01 00:00:00Z] end

    # A failing source keeps all of them.
    assert {:ok, %{sources: %{"shop" => :failed}}} =
             acquire(config(dir, %{"fail" => true}), later)

    shop = fn entries -> Enum.filter(entries, &(Snapshot.source_id(&1) == "shop")) end
    assert shop.(entries(dir)) == shop.(before)

    # A frozen one too, as frozen.
    config = config(dir, %{}, %{"mode" => "frozen"})
    assert {:ok, %{sources: %{"shop" => :kept}}} = acquire(config, later)
    assert shop.(entries(dir)) == Enum.map(shop.(before), &%{&1 | "mode" => "frozen"})
    assert {:ok, _} = build(config)

    # A part that is gone leaves the snapshot, and so do its blobs.
    {:ok, _} = acquire(config(dir, %{"parts" => [["web", %{"p.Web" => "p.Web"}]]}))
    assert ids(dir) == ["shop", "shop-x", "shop/web"]
  end

  test "parts without a valid or unique name are an error", %{tmp_dir: dir} do
    for parts <- [[["a/b", %{}]], [["", %{}]], [["a", %{}], ["a", %{}]]] do
      assert {:ok, report} = acquire(config(dir, %{"parts" => parts}))
      assert report.sources["shop"] == :failed
      assert [%{code: :invalid_connector_result}] = report.diagnostics
    end
  end
end
