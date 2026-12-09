// Splice's own mark on the SPLICE tab. One inline hook on FL's tab draw item: for the SPLICE tab FL draws the tab with
// a blank icon, then the mark is blended where FL's glyph would be, by FL's bitmap blend into FL's paint bitmap, in the
// colour FL gives the glyph. The mark is the alpha of a file of the installed Splice Sounds plug-in, read at run time,
// kept in memory only. Whatever is missing, the hook passes through and FL draws its glyph. Main thread.
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// From fm_mod_main: the hook, once FL's engine is loaded; a failure is logged and the tab keeps FL's icon.
void FLMSPLTabLogoInstall(void);
/// Whether the setting splice.tab_icon is "logo"; the strip is painted again.
void FLMSPLTabLogoSetOn(BOOL on);
/// Dev checks: another file in place of the plug-in's (nil: the plug-in's); the strip is painted again.
void FLMSPLTabLogoSetPath(NSString *_Nullable path);
/// Dev checks: the hook, the file, the mask, how often the mark was drawn and where last.
NSDictionary *FLMSPLTabLogoInfo(void);

NS_ASSUME_NONNULL_END
