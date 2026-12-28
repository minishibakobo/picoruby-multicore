/* picoruby-multicore: VM glue only.
 *
 * This file is compiled into libmruby, which does not carry the board SDK's
 * include paths, so it must not include any SDK header. The worker (the
 * MULTICORE_* functions declared in include/multicore.h) lives in
 * ports/<board>/multicore.c and is compiled by the board's firmware build
 * definition (the posix port is compiled here).
 *
 * The glue is thin and never raises: every method returns a status, a String
 * or nil, and mrblib/multicore.rb turns those into Ruby values and
 * Multicore::Error, so both VMs share one Ruby layer.
 */
#include <string.h>

#include "../include/multicore.h"

#define MC_NAME_MAX 64
#define MC_NAMES_MAX 512

/* The operations of _task, as mrblib/multicore.rb numbers them. */
static int
mc_task_op(const char *name, int op)
{
  switch (op) {
    case 0: return MULTICORE_named_start(name);
    case 1: MULTICORE_named_wake(name); return 0;
    case 2: return MULTICORE_named_stop(name);
    case 3: return MULTICORE_named_state(name);
    case 4: return MULTICORE_named_stack_free(name);
  }
  return -1;
}

#if defined(PICORB_VM_MRUBY)
#include "mruby/multicore.c"
#elif defined(PICORB_VM_MRUBYC)
#include "mrubyc/multicore.c"
#endif
