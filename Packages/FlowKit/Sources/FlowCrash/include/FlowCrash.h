#ifndef FLOW_CRASH_H
#define FLOW_CRASH_H
#include <stdint.h>

/// Writes the fatal signal, and where the crashing thread was, to `path` before the app dies as it would have anyway.
/// The file holds `signal code address\n` and then a return address per line, in hex, innermost first. Returns 0 when set up.
int flow_crash_install(const char *path);

/// Makes the thread that calls this the one `flow_sample_watched_thread` looks at.
void flow_watch_this_thread(void);

/// Where the watched thread is right now, innermost first, for finding out what a hang is stuck on. Fills at most `max`
/// addresses and returns how many; 0 when it didn't answer within a tenth of a second.
int flow_sample_watched_thread(uintptr_t *out, int max);

#endif
