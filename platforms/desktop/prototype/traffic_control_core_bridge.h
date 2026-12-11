#ifndef AVEN_DESKTOP_PROTOTYPE_TRAFFIC_CONTROL_BRIDGE_H_
#define AVEN_DESKTOP_PROTOTYPE_TRAFFIC_CONTROL_BRIDGE_H_

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

// UI-thread-only draft. The optional regular-window handle must belong to the
// workspace. No edits write to storage before Save. Close releases unsaved
// edits.
typedef void* AvenCoreTrafficControlHandle;
AvenCoreTrafficControlHandle aven_core_traffic_control_open(
    void* workspace,
    void* regular_window);
void aven_core_traffic_control_close(AvenCoreTrafficControlHandle draft);

enum AvenCoreTrafficEdit {
  AVEN_TRAFFIC_ADD,
  AVEN_TRAFFIC_REMOVE,
  AVEN_TRAFFIC_UP,
  AVEN_TRAFFIC_DOWN,
  AVEN_TRAFFIC_ENABLED,
  AVEN_TRAFFIC_MATCH,
  AVEN_TRAFFIC_PATTERN,
  AVEN_TRAFFIC_SPACE,
  AVEN_TRAFFIC_FALLBACK,
  AVEN_TRAFFIC_TEST_URL,
};
// Matches the shared TrafficMatch order. Host includes subdomains.
enum AvenCoreTrafficMatch {
  AVEN_TRAFFIC_HOST,
  AVEN_TRAFFIC_CONTAINS,
  AVEN_TRAFFIC_PREFIX,
  AVEN_TRAFFIC_EQUALS,
};
// IDs are UUID strings; enabled is "0"/"1", match is "0".."3". Fallback is
// "glance", "current" or an existing Space UUID. Text is UTF-8. Returns 1 on
// acceptance, 0 on invalid/stale input. Null id/value means empty text.
int32_t aven_core_traffic_control_edit(AvenCoreTrafficControlHandle draft,
                                       int32_t action,
                                       const char* id,
                                       const char* value);
typedef void (*AvenCoreTrafficStateVisitor)(void* context,
                                            const char* fallback,
                                            const char* test_url,
                                            const char* preview,
                                            const char* unavailable,
                                            int32_t valid);
typedef void (*AvenCoreTrafficSpaceVisitor)(void* context,
                                            const char* id,
                                            const char* name,
                                            const char* profile,
                                            int32_t available);
typedef void (*AvenCoreTrafficRuleVisitor)(void* context,
                                           const char* id,
                                           int32_t match,
                                           const char* pattern,
                                           const char* space,
                                           int32_t enabled);
// Visits one state, then current Spaces, then draft rules in precedence order.
// Pointers are borrowed only for the callback. Mutations refuse during visits.
// A missing target makes Save invalid; it never silently chooses another Space.
// A nonempty unavailable message hides all editor/test controls; no Space/rule
// rows follow. Protected-policy revocation requires a fresh draft after unlock.
int32_t aven_core_traffic_control_visit(AvenCoreTrafficControlHandle draft,
                                        void* context,
                                        AvenCoreTrafficStateVisitor state,
                                        AvenCoreTrafficSpaceVisitor space,
                                        AvenCoreTrafficRuleVisitor rule);
// Returns AvenCoreWorkspaceStatus. Release error with aven_core_dispose_string.
int32_t aven_core_traffic_control_save(AvenCoreTrafficControlHandle draft,
                                       char** error);

typedef void (*AvenCoreExternalDestinationVisitor)(void* context,
                                                   int32_t glance,
                                                   const char* space,
                                                   const char* profile,
                                                   int32_t available);
// Resolves only HTTP(S), using first match, then Glance/chord/default/current.
// Returns 1 after one callback; no selection/navigation or unlock is performed.
// Native must recheck live admission and route through its existing Space and
// profile transitions. A Space result names its owning profile; Native still
// applies Website Profile policy for the URL. unavailable preserves the exact
// locked target identity.
int32_t aven_core_workspace_external_destination(
    void* workspace,
    void* regular_window,
    const char* url,
    int32_t glance_chord,
    void* context,
    AvenCoreExternalDestinationVisitor visitor);

// Prepare (commit=0) returns the effective Website Profile UUID without a
// write. Commit (1) requires that ready_profile and the captured Space/owning
// profile still match current policy and selection; returns the newly selected
// tab UUID. Both preserve protected/profile admission. UTF-8 result/error are
// owned and released with aven_core_dispose_string. Status is
// AvenCoreWorkspaceStatus.
char* aven_core_workspace_external_page(void* workspace,
                                        void* regular_window,
                                        const char* url,
                                        const char* space,
                                        const char* owning_profile,
                                        const char* ready_profile,
                                        int32_t commit,
                                        int32_t* status,
                                        char** error);

// Registers only a still-current Glance route/effective profile. The native
// caller handles existing same-URL/profile Glance activation before creation.
char* aven_core_workspace_begin_external_glance(void* workspace,
                                                void* regular_window,
                                                const char* url,
                                                const char* ready_profile,
                                                const char* page,
                                                int32_t glance_chord);

#ifdef __cplusplus
}
#endif

#endif  // AVEN_DESKTOP_PROTOTYPE_TRAFFIC_CONTROL_BRIDGE_H_
