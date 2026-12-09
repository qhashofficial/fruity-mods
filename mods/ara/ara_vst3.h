// The VST3 and ARA COM calls of the ARA module, written from the public ABI (no SDK code): interface ids in the
// macOS byte order, vtable slots, a proxy factory and the one-shot wrap of `initialize` that binds an armed instance.
// Independent of FL: the offline host test runs it too.
#import <Foundation/Foundation.h>
#import "ARA_API/ARAInterface.h"
#import "ara_plug.h"

NS_ASSUME_NONNULL_BEGIN

/// VST3's tresult on macOS: 0 ok, 1 false, -1 no interface.
typedef int32_t FLMResult;

/// IComponent's interface id, in the macOS byte order.
extern const uint8_t FLMIIDComponent[16];
/// IAudioProcessor's interface id, in the macOS byte order.
extern const uint8_t FLMIIDAudioProcessor[16];

/// FUnknown::queryInterface on any VST3 object; `out` is NULL unless it answers 0.
FLMResult FLMVst3QueryInterface(void *object, const uint8_t *iid, void *_Nullable *_Nonnull out);
/// FUnknown::release; the references left.
uint32_t FLMVst3Release(void *object);

/// IPluginBase::initialize of a component.
FLMResult FLMVst3Initialize(void *component, void *_Nullable context);
/// IComponent::setActive.
FLMResult FLMVst3SetActive(void *component, BOOL on);
/// IComponent::getState into memory; nil when it fails.
NSData *_Nullable FLMVst3GetState(void *component);
/// IComponent::setState from memory.
FLMResult FLMVst3SetState(void *component, NSData *state);
/// The VST3 wrappers on the mod's gate (ara_plug.h) for a bound component: its process, setupProcessing,
/// setProcessing and setActive from its bind on. NO: no window of the mod's own (the table is full, or the vtable
/// can't be copied).
BOOL FLMARAGateInstall(void *component);
/// Registers the VST3 format's calls (ara_plug.h). Once, before anything binds.
void FLMARAVst3Start(void);
/// IAudioProcessor::setProcessing.
FLMResult FLMVst3SetProcessing(void *processor, BOOL on);

/// The factory offers a class of category "ARA Main Factory Class".
BOOL FLMARAFactoryHasARA(void *factory);

/// A proxy for `factory` that forwards every call. It takes over the caller's reference: its last release releases
/// `factory`. NULL when out of memory.
void *_Nullable FLMARAWrapFactory(void *factory);
/// `factory` is one of the mod's proxies.
BOOL FLMARAIsProxy(void *factory);

// The proxies act on the pending binding (ara_plug.h): the next component one of them creates that answers ARA's
// IPlugInEntryPoint2 gets the binder called once, right after the host's own `initialize` on it returned; its
// terminate stays wrapped and reports FL's end of it (FLMARAPlugTerminated).

/// A copy of `object`'s vtable (with its two header slots) to install with one method replaced; NULL if unreadable.
void *_Nullable *_Nullable FLMVst3VtableCopy(void *_Nullable object);
/// The component's ARA factory (ARA's IPlugInEntryPoint); NULL when it has none.
const ARAFactory *_Nullable FLMARAComponentFactory(void *component);
/// Binds the component to `controller` (ARA's IPlugInEntryPoint2) with all three roles; NULL when it refuses.
const ARAPlugInExtensionInstance *_Nullable FLMARABind(void *component, ARADocumentControllerRef controller);

NS_ASSUME_NONNULL_END
