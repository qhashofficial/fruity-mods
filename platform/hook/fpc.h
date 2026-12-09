// Free Pascal values FL's functions expect.
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// A constant FPC UnicodeString for `text` (header: codepage 1200, element size 2, refcount -1,
/// length; then UTF-16 + NUL). Refcount -1 means FL never frees or modifies it. Cached per text,
/// never freed. Returns the data pointer, which is what FPC passes around. Safe from any thread.
const void *FLMFpcConstString(NSString *text);
/// The text of an FPC UnicodeString FL keeps (its data pointer; NULL is FPC's empty string). "" for NULL and for a
/// length outside 1 to 4095.
NSString *FLMFpcString(const void *_Nullable s);

NS_ASSUME_NONNULL_END
