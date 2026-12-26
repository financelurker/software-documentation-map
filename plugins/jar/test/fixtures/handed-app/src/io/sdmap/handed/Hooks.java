// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.handed;

import java.util.List;
import java.util.TimerTask;
import java.util.concurrent.Callable;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.FutureTask;
import java.util.concurrent.LinkedBlockingQueue;
import java.util.concurrent.ThreadPoolExecutor;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.locks.AbstractQueuedSynchronizer;

/** Calls methods of the JDK that run what its classes override. */
class Hooks {
  static class Pool extends ThreadPoolExecutor {
    Pool() {
      super(1, 1, 0, TimeUnit.SECONDS, new LinkedBlockingQueue<>());
    }

    protected void beforeExecute(Thread thread, Runnable task) {}

    protected void terminated() {}
  }

  static class Latch extends AbstractQueuedSynchronizer {
    protected boolean tryAcquire(int count) {
      return true;
    }

    protected boolean tryRelease(int count) {
      return true;
    }
  }

  static class Result extends FutureTask<String> {
    Result(Callable<String> work) {
      super(work);
    }

    protected void done() {}

    protected void setException(Throwable error) {}
  }

  static class Tick extends TimerTask {
    public void run() {}
  }

  static class Job implements Callable<String> {
    public String call() {
      return "";
    }
  }

  void execute() {
    new Pool().execute(null);
  }

  void shutdown() {
    new Pool().shutdown();
  }

  void acquire() {
    new Latch().acquire(1);
  }

  void result() {
    new Result(null).run();
  }

  void cancel() {
    new Tick().cancel();
  }

  void started() {
    Thread thread = new Thread(new Tick());
    thread.start();
  }

  void idle() {
    new Thread(new Tick());
  }

  void one(ExecutorService pool, boolean first, Runnable other) {
    pool.execute(first ? new Tick() : other);
  }

  void all(ExecutorService pool) throws Exception {
    pool.invokeAll(List.of(new Job(), new Job()));
  }
}
