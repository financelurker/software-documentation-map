# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: Apache-2.0

defmodule SdmapSdk.ParallelTest do
  use ExUnit.Case, async: true

  import ExUnit.CaptureLog

  alias SdmapSdk.Parallel

  doctest Parallel

  test "the first item that fails is reported, whichever fails first" do
    fail = fn n ->
      Process.sleep(40 - 10 * n)
      raise ArgumentError, "item #{n}"
    end

    log =
      capture_log(fn ->
        assert_raise ArgumentError, "item 1", fn ->
          [1, 2, 3] |> Parallel.stream(fail, max_concurrency: 3) |> Stream.run()
        end
      end)

    assert log == ""
  end

  test "a throw and an exit reach the caller" do
    assert catch_throw([1] |> Parallel.stream(&throw/1) |> Stream.run()) == 1
    assert catch_exit([1] |> Parallel.stream(&exit/1) |> Stream.run()) == 1
    assert catch_throw(fn -> throw(1) end |> Parallel.async() |> Parallel.await()) == 1
  end
end
