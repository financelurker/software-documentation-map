# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCore.IsolatedTest do
  use ExUnit.Case, async: true

  import SdmapCore.TestHelper

  alias SdmapCore.Isolated

  # Fails the way `how` says.
  def fail("raise"), do: raise("boom")
  def fail("throw"), do: throw({:boom, self()})
  def fail("exit"), do: exit({:boom, self()})

  def fail("task"),
    do: [1] |> Task.async_stream(fn _ -> raise "boom" end) |> Enum.map(fn {:ok, r} -> r end)

  def fail("link") do
    spawn_link(fn -> raise "boom" end)
    receive do: ({:EXIT, _, reason} -> exit(reason))
  end

  def fail("await"), do: Task.await(Task.async(fn -> throw(self()) end))

  for {kind, function, extra} <- [
        {:Connector, :acquire, []},
        {:Analyzer, :analyze, [requires: [], provides: [], reads: []]},
        {:Inferencer, :infer, []}
      ] do
    defmodule Module.concat(__MODULE__, kind) do
      @behaviour Module.concat(SdmapSdk, kind)
      def type, do: "failing"
      def sdk_version, do: "0.1.0"
      def validate_options(_), do: :ok
      for {name, value} <- extra, do: def(unquote(name)(), do: unquote(value))
      def unquote(function)(input), do: SdmapCore.IsolatedTest.fail(input.options["how"])
    end
  end

  defmodule Output do
    @behaviour SdmapSdk.Output
    def type, do: "failing"
    def sdk_version, do: "0.1.0"
    def validate_options(_), do: :ok
    def render(_input, options), do: SdmapCore.IsolatedTest.fail(options["how"])
  end

  # Two analyzers that are asked together whether they apply.
  for {name, type} <- [Undecided: "undecided", Willing: "willing"] do
    defmodule Module.concat(__MODULE__, name) do
      @behaviour SdmapSdk.Analyzer
      def type, do: unquote(type)
      def sdk_version, do: "0.1.0"
      def validate_options(_), do: :ok
      def requires, do: []
      def provides, do: []
      def reads, do: []

      if name == :Undecided,
        do: def(applies?(input), do: SdmapCore.IsolatedTest.fail(hd(input.sources).id)),
        else: def(applies?(_input), do: true)

      def analyze(_input), do: {:ok, %SdmapSdk.Analyzer.Contribution{}}
    end
  end

  @failing [__MODULE__.Connector, __MODULE__.Analyzer, __MODULE__.Inferencer, __MODULE__.Output]

  @messages %{
    "raise" => "boom",
    "throw" => "it threw a value",
    "exit" => "it exited",
    "task" => "no function clause matching in anonymous fn/1 in SdmapCore.IsolatedTest.fail/1",
    "link" => "boom",
    "await" => "it threw a value"
  }

  for {how, message} <- @messages do
    @tag :tmp_dir
    test "each kind of plugin may fail with #{how}: it is reported, the rest goes on", %{
      tmp_dir: dir
    } do
      failing = %{"type" => "failing", "options" => %{"how" => unquote(how)}}
      items = %{"items" => %{"x.Y" => ""}}
      good = %{"id" => "a", "type" => "fake", "mode" => "refreshed", "options" => items}
      bad = Map.merge(failing, %{"id" => "b", "mode" => "refreshed"})
      plugins = plugins() ++ @failing

      config = write_config(dir, %{"sources" => [good, bad]})
      assert {:ok, acquired} = SdmapCore.acquire(config, plugins, now: now())
      assert acquired.sources == %{"a" => :acquired, "b" => :failed}
      assert [%{code: :connector_crashed, message: message}] = acquired.diagnostics
      assert message == "the connector failed: " <> unquote(message)

      config =
        write_config(dir, %{
          "sources" => [good],
          "analyzers" => [%{"type" => "fake"}, failing],
          "inferencers" => [failing, %{"type" => "summary"}],
          "outputs" => [
            Map.put(failing, "path", "out/failing"),
            %{"type" => "lines", "path" => "out/lines"}
          ]
        })

      assert {:ok, report} = SdmapCore.build(config, plugins)

      assert for(%{severity: :error} = d <- report.diagnostics, do: {d.code, d.message}) == [
               {:analyzer_crashed, "the analyzer failed: " <> unquote(message)},
               {:inferencer_crashed, "the inferencer failed: " <> unquote(message)},
               {:output_crashed, "the output failed: " <> unquote(message)}
             ]

      assert [%{"value" => 0}] = report.map["inferences"]
      written = tree(Path.join(dir, "out"))
      assert written["lines/elements.txt"] =~ "unit x.Y"
      refute Enum.any?(written, fn {path, _} -> path =~ "failing" end)

      assert {:ok, again} = SdmapCore.build(config, plugins, cache: false)
      assert again.diagnostics == report.diagnostics
      assert tree(Path.join(dir, "out")) == written
    end
  end

  for how <- ~w(raise throw exit task link await) do
    @tag :tmp_dir
    test "an analyzer whose applies? fails with #{how} does not apply", %{tmp_dir: dir} do
      source = %{
        "id" => unquote(how),
        "type" => "fake",
        "mode" => "refreshed",
        "options" => %{"items" => %{"x.Y" => ""}}
      }

      config = write_config(dir, %{"sources" => [source]})
      plugins = [__MODULE__.Undecided, __MODULE__.Willing | plugins()]
      assert {:ok, _} = SdmapCore.acquire(config, plugins, now: now())
      assert {:ok, report} = SdmapCore.build(config, plugins)

      assert %{"status" => "not_applicable"} =
               Enum.find(report.map["analyzers"], &(&1["type"] == "undecided"))

      # The analyzers asked together with it still run.
      assert %{"status" => "ran"} =
               Enum.find(report.map["analyzers"], &(&1["type"] == "willing"))
    end
  end

  test "the results come in the order of the inputs, a crash in its place" do
    results =
      Isolated.map([30, 0, 10], fn
        0 -> exit(:boom)
        ms -> Process.sleep(ms) && ms
      end)

    assert results == [{:ok, 30}, {:crashed, "it exited with :boom"}, {:ok, 10}]
    assert Isolated.map([], & &1) == []
  end

  test "a crash of a linked process counts even if the plugin goes on" do
    crash = fn _ ->
      pid = spawn_link(fn -> exit({:boom, self()}) end)
      ref = Process.monitor(pid)
      receive do: ({:DOWN, ^ref, _, _, _} -> :done)
    end

    assert Isolated.run(nil, crash) == {:crashed, "it exited"}
  end

  test "the caller is as before: no trap, no messages, and its own links end it" do
    assert Isolated.run(nil, fn _ -> fail("await") end) == {:crashed, "it threw a value"}
    assert Process.info(self(), [:trap_exit, :messages]) == [trap_exit: false, messages: []]

    {pid, ref} =
      spawn_monitor(fn ->
        linked = spawn_link(fn -> receive do: (:go -> exit(:linked)) end)

        Isolated.run(nil, fn _ ->
          ref = Process.monitor(linked)
          send(linked, :go)
          receive do: ({:DOWN, ^ref, _, _, _} -> :done)
        end)
      end)

    assert_receive {:DOWN, ^ref, :process, ^pid, :linked}
  end

  test "processes linked to the plugin end with it" do
    start = fn result ->
      fn test ->
        send(test, {:left, spawn_link(fn -> Process.sleep(:infinity) end)})
        result.()
      end
    end

    for result <- [fn -> :done end, fn -> raise "boom" end, fn -> fail("task") end] do
      Isolated.run(self(), start.(result))
      assert_receive {:left, pid}
      ref = Process.monitor(pid)
      assert_receive {:DOWN, ^ref, :process, ^pid, _reason}
    end
  end
end
