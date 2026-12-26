# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaArchive.HooksTest do
  use ExUnit.Case, async: true

  alias SdmapJavaArchive.{Hierarchy, Hooks}

  doctest Hooks

  test "tells what a call runs, may run and never runs" do
    pool = "java.util.concurrent.ThreadPoolExecutor"

    assert {run, []} = Hooks.runs(pool, "submit")
    assert "newTaskFor" in run
    assert Hooks.runs(pool, "shutdown") == {[], ["terminated"]}
    assert Hooks.runs(pool, "getQueue") == {[], []}
    assert Hooks.runs(pool, "unknown") == nil
    assert Hooks.runs(nil, "submit") == nil
  end

  test "a method that only keeps a task does not run it" do
    refute Hooks.runner?("java.util.concurrent.BlockingQueue", "add")
    refute Hooks.starts?("java.lang.Thread", "join")
  end

  test "finds the library class behind the super classes of the source" do
    class = &%{name: &1, kind: "class", super: &2, interfaces: [], access: [], methods: []}

    hierarchy =
      Hierarchy.new([class.("a.Pool", "a.Base"), class.("a.Base", "java.lang.Thread")])

    assert Hierarchy.base(hierarchy, "a.Pool") == "java.lang.Thread"
    assert Hierarchy.base(hierarchy, "b.Unknown") == nil
  end
end
