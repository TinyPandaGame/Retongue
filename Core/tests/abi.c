/* Compile independently against the exported C interface. */
#include "dsime.h"
#include <assert.h>
#include <stdatomic.h>
#include <string.h>
#include <time.h>

static atomic_bool done;
static uint64_t delivered;
static void receive(void *context, uint64_t id, int32_t status,
                    int32_t final, const char *text) {
    assert(!atomic_load(&done));
    assert(status == DS_OK && final && strcmp(text, context) == 0);
    delivered = id;
    atomic_store(&done, 1);
}

int main(void) {
    DsEngine *engine = ds_engine_new(NULL);
    assert(engine && ds_engine_debounce_ms(engine) == 500);
    DsSession *session = ds_session_new(engine);
    assert(session && ds_session_set_languages(session,"zh-Hans","zh-Hans") == DS_OK);
    assert(ds_engine_set_api_key(engine, "") == DS_OK);
    char original[] = "你好";
    assert(ds_session_set_source(session, original, "ni hao") == DS_OK);
    uint64_t id = ds_session_convert_stream(session, receive, original);
    assert(id != 0);
    clock_t start = clock();
    while (!atomic_load(&done)) assert(clock()-start < 2*CLOCKS_PER_SEC);
    assert(delivered == id);
    ds_session_reset(session);
    char *input = ds_session_get_input(session);
    assert(input && !*input);
    ds_string_free(input);
    ds_session_free(session);
    ds_engine_free(engine);
    return 0;
}
