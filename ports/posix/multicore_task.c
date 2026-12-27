/* posix: each task is a pthread, so the tests of a machine run real concurrency. It takes no
 * signal: the VMs' timer signal has to interrupt the VM's own thread. */
#define _POSIX_C_SOURCE 200809L
#include <errno.h>
#include <pthread.h>
#include <sched.h>
#include <signal.h>
#include <stdlib.h>
#include <time.h>

#include "../../include/multicore.h"
#include "../../include/multicore_task.h"

#define GET(v)    __atomic_load_n(&(v), __ATOMIC_ACQUIRE)
#define SET(v, x) __atomic_store_n(&(v), (x), __ATOMIC_RELEASE)

typedef struct {
  pthread_t thread;
  pthread_mutex_t mutex;
  pthread_cond_t changed;
  bool woken;
} thread_t;

static struct timespec
after_ms(uint32_t ms)
{
  struct timespec at;
  clock_gettime(CLOCK_REALTIME, &at);
  at.tv_sec += ms / 1000;
  at.tv_nsec += (long)(ms % 1000) * 1000000L;
  if (at.tv_nsec >= 1000000000L) {
    at.tv_sec++;
    at.tv_nsec -= 1000000000L;
  }
  return at;
}

static void
rest(multicore_task_t *task, int32_t wait)
{
  thread_t *self = task->handle;
  const struct timespec until = after_ms(wait > 0 ? (uint32_t)wait : 0);
  int late = 0;
  pthread_mutex_lock(&self->mutex);
  while (!self->woken && late != ETIMEDOUT) {
    late = wait == MULTICORE_TASK_UNTIL_WOKEN ? pthread_cond_wait(&self->changed, &self->mutex)
                                              : pthread_cond_timedwait(&self->changed, &self->mutex, &until);
  }
  self->woken = false;
  pthread_mutex_unlock(&self->mutex);
}

static void *
task_main(void *arg)
{
  multicore_task_t *task = arg;
  while (!GET(task->stopping)) {
    const int32_t wait = task->config.step(task->config.context);
    if (wait <= MULTICORE_TASK_END) break;
    if (wait != 0) rest(task, wait);
  }
  thread_t *self = task->handle;
  pthread_mutex_lock(&self->mutex);
  SET(task->alive, 0);
  pthread_cond_broadcast(&self->changed);
  pthread_mutex_unlock(&self->mutex);
  return NULL;
}

static void
reap(multicore_task_t *task)
{
  thread_t *thread = task->handle;
  pthread_join(thread->thread, NULL);
  pthread_cond_destroy(&thread->changed);
  pthread_mutex_destroy(&thread->mutex);
  free(thread);
  task->handle = NULL;
}

int
MULTICORE_task_start(multicore_task_t *task, const multicore_task_config_t *config)
{
  if (task->handle != NULL) {
    if (GET(task->alive)) return MULTICORE_OK;
    reap(task);
  }
  if (config->priority < 1) return MULTICORE_START_FAILED;
  thread_t *thread = calloc(1, sizeof *thread);
  if (thread == NULL) return MULTICORE_NO_MEMORY;
  pthread_mutex_init(&thread->mutex, NULL);
  pthread_cond_init(&thread->changed, NULL);
  task->config = *config;
  task->handle = thread;
  SET(task->stopping, 0);
  SET(task->alive, 1);
  sigset_t all, before;
  sigfillset(&all);
  pthread_sigmask(SIG_SETMASK, &all, &before);
  const int failed = pthread_create(&thread->thread, NULL, task_main, task);
  pthread_sigmask(SIG_SETMASK, &before, NULL);
  if (!failed) return MULTICORE_OK;
  SET(task->alive, 0);
  task->handle = NULL;
  free(thread);
  return MULTICORE_NO_MEMORY;
}

void
MULTICORE_task_wake(multicore_task_t *task)
{
  thread_t *thread = task->handle;
  if (thread == NULL) return;
  pthread_mutex_lock(&thread->mutex);
  thread->woken = true;
  pthread_cond_broadcast(&thread->changed);
  pthread_mutex_unlock(&thread->mutex);
}

bool
MULTICORE_task_wake_from_isr(multicore_task_t *task)
{
  MULTICORE_task_wake(task);
  return false;
}

bool
MULTICORE_task_stop(multicore_task_t *task, uint32_t timeout_ms)
{
  thread_t *thread = task->handle;
  if (thread == NULL) return true;
  SET(task->stopping, 1);
  MULTICORE_task_wake(task);
  const struct timespec until = after_ms(timeout_ms);
  int late = 0;
  pthread_mutex_lock(&thread->mutex);
  while (GET(task->alive) && late != ETIMEDOUT) late = pthread_cond_timedwait(&thread->changed, &thread->mutex, &until);
  pthread_mutex_unlock(&thread->mutex);
  if (GET(task->alive)) return false;
  reap(task);
  return true;
}

bool
MULTICORE_task_alive(multicore_task_t *task)
{
  return GET(task->alive);
}

int
MULTICORE_task_stack_free(multicore_task_t *task)
{
  (void)task;
  return 0;
}

_Static_assert(sizeof(pthread_mutex_t) <= sizeof(((multicore_lock_t *)0)->memory), "a lock of multicore_task.h is too small");

/* The first user makes the lock, and any other waits for that: 0 not made, 1 being made, 2 made. */
void
MULTICORE_lock(multicore_lock_t *lock)
{
  if (GET(lock->made) != 2) {
    int32_t nobody = 0;
    if (__atomic_compare_exchange_n(&lock->made, &nobody, 1, false, __ATOMIC_ACQ_REL, __ATOMIC_ACQUIRE)) {
      pthread_mutex_init((pthread_mutex_t *)lock->memory, NULL);
      SET(lock->made, 2);
    }
    while (GET(lock->made) != 2) sched_yield();
  }
  pthread_mutex_lock((pthread_mutex_t *)lock->memory);
}

void
MULTICORE_unlock(multicore_lock_t *lock)
{
  pthread_mutex_unlock((pthread_mutex_t *)lock->memory);
}
