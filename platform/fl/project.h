// The project service: backups of the projects a modded FL opens (from the app or inside FL), kept by count in the
// support folder; the journal of recent projects (state/recent.json) the manager app lists; the manager's requests to
// open a project in a running modded FL; and what mods learn about a project being opened.
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Posted on the main thread once per project FL opens (or a new one, FL's first at its start); userInfo "path" when FL
/// opened a file (not for a new project or a template).
extern NSString *const FLMProjectOpened;
/// YES while FL opens a project file through its open the platform hooks: FL's history reset then posts nothing.
BOOL FLMProjectOpening(void);

/// Starts the service; call from the constructor. $FLMODS_OPEN_PROJECT (the app's launch with a project) is backed up
/// before FL reads it; the app's open requests (the distributed notification org.fruitymods.open-project, object: this
/// pid as text, userInfo "path") are backed up and handed to FL's own application:openFile:; FL's own open of a file
/// (anchor project_open_ui) is hooked once FL's engine loads: the .flp backed up before FL reads it, journalled and
/// FLMProjectOpened posted with the path once FL opened it.
void FLMProjectStart(void);
/// Backs `path` up as the settings say (platform.backup_on_open, platform.backup_keep), prunes, journals. YES when done
/// or not needed (off, unchanged since its newest backup, a file inside the backups folder); NO with `why` otherwise, a
/// log line and a bubble saying so: a failed backup never stops the open. Main thread.
BOOL FLMProjectBackup(NSString *path, NSString *_Nullable *_Nullable why);
/// A project's backup folder name. Pure: "<file name without extension> <first 8 hex of sha256 of the path's UTF-8>"
/// (cases in tests/shared_cases.json).
NSString *FLMBackupFolderName(NSString *projectPath);
/// A backup's file name: "yyyy-MM-dd HH.mm.ss.<ext>", local time. Pure.
NSString *FLMBackupFileName(NSDate *date, NSString *extension);
/// The oldest of the platform's own backups among `names` beyond `keep` (other files don't count); none for keep 0.
/// Pure.
NSArray<NSString *> *FLMBackupsToPrune(NSArray<NSString *> *names, NSInteger keep);
/// Whether a file needs a new backup: NO when the newest backup has its size and modification date. Pure.
BOOL FLMBackupNeeded(NSDictionary *_Nullable newestBackupAttributes, NSDictionary *fileAttributes);

NS_ASSUME_NONNULL_END
