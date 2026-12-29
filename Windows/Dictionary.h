#pragma once
#include <rime_api.h>
#include <string>
#include <cstring>
#include <cstdint>
namespace dictionary {
inline RimeApi* api{};
inline RimeSessionId sessions[3]{};
// One read-only scratch session per schema. The RPC lock serializes queries;
// no input, selection or learning survives the lookup.
inline bool init(const char* data, const char* staging,bool prepare) {
    api=rime_get_api();
    if (!api || !RIME_PROVIDED(api,set_input)) return false;
    RimeTraits t{};
    RIME_STRUCT_INIT(RimeTraits,t);
    t.shared_data_dir=data;
    t.user_data_dir=staging;
    t.distribution_name="Retongue";
    t.distribution_code_name="retongue";
    t.distribution_version="0.0.4";
    t.app_name="rime.retongue";
    t.min_log_level=3;
    t.log_dir="";
    api->setup(&t);
    api->initialize(&t);
    if (prepare && api->start_maintenance(True)) api->join_maintenance_thread();
    const char* schemas[]={"luna_pinyin_simp","luna_pinyin","retongue_jyutping"};
    for (unsigned i=0;i<3;++i) {
        sessions[i]=api->create_session();
        if (!sessions[i] || !api->select_schema(sessions[i],schemas[i])) return false;
        api->set_option(sessions[i],"ascii_mode",False);
        api->set_option(sessions[i],"simplification",i==0);
        api->set_option(sessions[i],"variants_hk",i==2);
    }
    return true;
}
inline uint32_t lookup(uint32_t source,const char* raw,uint32_t page,char* out) noexcept {
    if(source>=3 || !raw || !out || page>99) return 0;
    auto id=sessions[source];
    if (!id || !api->set_input(id,raw)) return 0;
    RimeCandidateListIterator it{};
    uint32_t n=0;
    if (api->candidate_list_from_index(id,&it,static_cast<int>(page*5))) {
        while(n<5 && api->candidate_list_next(&it)) {
            const auto* word=it.candidate.text;
            if (!word || !word[0]) continue;
            size_t len=std::strlen(word);
            if (len<256) { std::memcpy(out+n*256,word,len+1); ++n; }
        }
        api->candidate_list_end(&it);
    }
    api->clear_composition(id);
    return n;
}
inline void close() {
    if (!api) return;
    for(auto id:sessions) if (id) api->destroy_session(id);
    api->finalize();
}
}
