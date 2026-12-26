# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaArchive.LaterTest do
  use ExUnit.Case, async: true

  alias SdmapJavaArchive.Later

  doctest Later

  @future "java.util.concurrent.CompletableFuture"
  @pool "java.util.concurrent.ThreadPoolExecutor"
  @rejected "Ljava/util/concurrent/RejectedExecutionHandler;"

  test "what keeps code, and which calls leave it alone" do
    thread = Later.keeper("java.util.concurrent.ThreadFactory#newThread(Ljava/lang/Runnable;)V")
    assert Later.still?(thread, "setDaemon")
    refute Later.still?(thread, "start")
    refute Later.still?(nil, "setDaemon")
    assert Later.keeper("java.util.concurrent.FutureTask#run()V") == nil
  end

  test "what a callback waits for" do
    assert Later.only_on(@future <> "#thenRunAsync(Ljava/lang/Runnable;)V", 0) == :result
    assert Later.only_on(@future <> "#exceptionally(Ljava/util/function/Function;)V", 0) == :error
    assert Later.only_on(@future <> "#handle(Ljava/util/function/BiFunction;)V", 0) == nil
    assert Later.only_on(@pool <> "#<init>(I#{@rejected})V", 1) == :rejected
    assert Later.only_on(@pool <> "#<init>(I#{@rejected})V", 0) == nil
    assert Later.only_on("a.Own#thenRun(Ljava/lang/Runnable;)V", 0) == nil
  end

  test "which futures have no result, and which calls give them none" do
    assert Later.open?(%{"kind" => "create", "class" => @future})
    assert Later.open?(%{"kind" => "call", "method" => @future <> "#failedFuture(L;)L;"})
    refute Later.open?(%{"kind" => "call", "method" => @future <> "#completedFuture(L;)L;"})
    assert Later.resultless?(@future <> "#cancel(Z)Z")
    refute Later.resultless?(@future <> "#complete(Ljava/lang/Object;)Z")
  end
end
