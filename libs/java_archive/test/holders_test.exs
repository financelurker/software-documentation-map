# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaArchive.HoldersTest do
  use ExUnit.Case, async: true

  alias SdmapJavaArchive.Holders

  doctest Holders

  @object "Ljava/lang/Object;"
  @in_concurrent "java.util.concurrent."

  test "what the result of a call is one of" do
    for {key, sources} <- %{
          "ExecutorService#submit(Ljava/util/concurrent/Callable;)Lx;" => [{:returned, 0}],
          "ExecutorService#submit(Ljava/lang/Runnable;)Lx;" => [],
          "ExecutorService#submit(Ljava/lang/Runnable;#{@object})Lx;" => [{:argument, 1}],
          "ExecutorService#invokeAll(Ljava/util/Collection;)Lx;" => [{:each_returned, 0}],
          "CompletableFuture#getNow(#{@object})#{@object}" => [:element, {:argument, 0}],
          "CompletableFuture#anyOf([Lx;)Lx;" => [:results],
          "ConcurrentMap#merge(#{@object}#{@object}Lx;)#{@object}" => [
            {:argument, 1},
            {:returned, 2}
          ],
          "Future#isDone()Z" => nil,
          "Future#state()Lx;" => nil
        } do
      assert {key, Holders.result(@in_concurrent <> key)} == {key, sources}
    end
  end

  test "what a call puts there" do
    for {key, sources} <- %{
          "BlockingQueue#offer(#{@object}JLjava/util/concurrent/TimeUnit;)Z" => [{:argument, 0}],
          "atomic.AtomicReference#compareAndSet(#{@object}#{@object})Z" => [{:argument, 1}],
          "atomic.AtomicStampedReference#set(#{@object}I)V" => [{:argument, 0}],
          "atomic.AtomicReference#updateAndGet(Lx;)#{@object}" => [{:returned, 0}],
          "ConcurrentMap#computeIfAbsent(#{@object}Lx;)#{@object}" => [{:returned, 1}],
          "BlockingQueue#size()I" => [],
          "ConcurrentNavigableMap#headMap(#{@object})Lx;" => nil
        } do
      assert {key, Holders.added(@in_concurrent <> key)} == {key, sources}
    end
  end

  test "which objects hold what the code puts there, and which calls give them back" do
    assert Holders.created?("java.util.concurrent.LinkedBlockingDeque")
    refute Holders.created?("java.util.concurrent.CountDownLatch")
    assert Holders.empty?("java.util.concurrent.ConcurrentHashMap#newKeySet()Lx;")
    assert Holders.same?("java.util.concurrent.CompletableFuture#orTimeout(JLx;)Lx;")
    refute Holders.same?("java.util.concurrent.CompletableFuture#thenApply(Lx;)Lx;")
  end
end
