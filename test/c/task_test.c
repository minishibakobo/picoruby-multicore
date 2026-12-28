/* The tasks and the lock of the posix port, without a VM and without a kernel table. */
#include <stdio.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

#include "multicore.h"
#include "multicore_task.h"

static int failures;
#define CHECK(c) do { if (!(c)) { printf("FAIL line %d: %s\n", __LINE__, #c); failures++; } } while (0)
#define GET(v) __atomic_load_n(&(v), __ATOMIC_ACQUIRE)
#define SET(v, x) __atomic_store_n(&(v), (x), __ATOMIC_RELEASE)

typedef struct {
  int32_t answer, steps, nap_ms;
} script_t;

static int32_t
play(void *context)
{
  script_t *script = context;
  const int32_t nap = GET(script->nap_ms);
  if (nap) usleep(nap * 1000);
  __atomic_add_fetch(&script->steps, 1, __ATOMIC_SEQ_CST);
  return GET(script->answer);
}

static bool
reaches(script_t *script, int32_t steps)
{
  int i;
  for (i = 0; i < 2000 && GET(script->steps) < steps; i++) usleep(1000);
  return GET(script->steps) >= steps;
}

static multicore_lock_t lock;
static int shared;

static int32_t
add(void *context)
{
  int *left = context;
  MULTICORE_lock(&lock);
  shared++;
  MULTICORE_unlock(&lock);
  return --*left ? 0 : MULTICORE_TASK_END;
}

int
main(void)
{
  int i;
  script_t script = { MULTICORE_TASK_UNTIL_WOKEN, 0, 0 };
  multicore_task_t task = { 0 };
  multicore_task_config_t config = { .name = "play", .step = play, .context = &script, .core = 1, .priority = 1, .stack_bytes = 4096 };

  CHECK(!MULTICORE_task_alive(&task));
  CHECK(MULTICORE_task_stop(&task, 0));
  MULTICORE_task_wake(&task);

  /* the first step at once, then one for each wake; a start of a running task changes nothing */
  CHECK(MULTICORE_task_start(&task, &config) == MULTICORE_OK);
  CHECK(reaches(&script, 1));
  CHECK(MULTICORE_task_start(&task, &config) == MULTICORE_OK);
  usleep(30000);
  CHECK(GET(script.steps) == 1);
  MULTICORE_task_wake(&task);
  CHECK(reaches(&script, 2));
  CHECK(!MULTICORE_task_wake_from_isr(&task));
  CHECK(reaches(&script, 3));

  /* a wake during a step is not lost */
  SET(script.nap_ms, 100);
  MULTICORE_task_wake(&task);
  usleep(50000);
  MULTICORE_task_wake(&task);
  CHECK(reaches(&script, 5));
  SET(script.nap_ms, 0);

  /* a wait in milliseconds passes by itself, and a wake or a stop cuts it short */
  SET(script.answer, 5);
  MULTICORE_task_wake(&task);
  CHECK(reaches(&script, 10));
  SET(script.answer, 60000);
  usleep(50000);
  SET(script.steps, 0);
  MULTICORE_task_wake(&task);
  CHECK(reaches(&script, 1));
  CHECK(MULTICORE_task_stop(&task, 1000));
  CHECK(!MULTICORE_task_alive(&task));

  /* a task that ends by itself starts again, and stop frees one that has ended */
  SET(script.answer, MULTICORE_TASK_END);
  for (i = 0; i < 50; i++) {
    SET(script.steps, 0);
    CHECK(MULTICORE_task_start(&task, &config) == MULTICORE_OK);
    while (MULTICORE_task_alive(&task)) usleep(100);
    CHECK(GET(script.steps) == 1);
  }
  CHECK(MULTICORE_task_stop(&task, 0));

  /* a stop that a step outlasts says so, and a later one frees the task */
  SET(script.answer, 0);
  SET(script.nap_ms, 300);
  CHECK(MULTICORE_task_start(&task, &config) == MULTICORE_OK);
  usleep(50000);
  CHECK(!MULTICORE_task_stop(&task, 20));
  CHECK(MULTICORE_task_alive(&task));
  CHECK(MULTICORE_task_stop(&task, 2000));

  config.priority = 0;
  CHECK(MULTICORE_task_start(&task, &config) == MULTICORE_START_FAILED);

  /* four tasks and one lock, which the first of them makes */
  {
    multicore_task_t adders[4] = { 0 };
    int left[4];
    for (i = 0; i < 4; i++) {
      left[i] = 5000;
      const multicore_task_config_t adding = { .name = "add", .step = add, .context = &left[i], .priority = 1 };
      CHECK(MULTICORE_task_start(&adders[i], &adding) == MULTICORE_OK);
    }
    for (i = 0; i < 4; i++) {
      while (MULTICORE_task_alive(&adders[i])) usleep(1000);
      CHECK(MULTICORE_task_stop(&adders[i], 0));
    }
    CHECK(shared == 20000);
  }

  printf(failures ? "FAILED\n" : "ok\n");
  return failures != 0;
}
