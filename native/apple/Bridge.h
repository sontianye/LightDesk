#include <stdbool.h>
#include <stdint.h>
#include <stddef.h>

// One owner per connection. Run blocks on a background thread. The callback
// borrows its bytes for this call only. Release after run and all sends return.
typedef struct LDClient LDClient;
typedef bool (*LDSink)(void *, uint8_t, const uint8_t *, size_t);
LDClient *ld_client(void);
void ld_run(LDClient *, const char *, const char *, void *, LDSink);
void ld_input(LDClient *, const uint8_t *, size_t, bool);
void ld_stop(LDClient *);
void ld_release(LDClient *);
