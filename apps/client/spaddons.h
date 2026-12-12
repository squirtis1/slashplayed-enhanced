// Optional addons fetched directly from their publisher, before the game loads. Nothing is fetched
// after a valid package is cached; a failure is logged and never prevents playing the game.
#import "spcdn.h"

NS_ASSUME_NONNULL_BEGIN
// The default addons the flavor supports (Bagnon, Auctionator, HealBot, RestedXP Guides, OneForAll for
// Forever), cached in `cache`: one log line each, joined by newlines.
NSString *sp_default_addons_place(NSString *cache, NSString *game, NSString *flavor, SPFetch fetch);

// Shared package installer, also exercised with made-up ZIPs in the companion tests. SHA-256 is pinned
// by the caller. Only files under `names` are accepted, each folder with a TOC of its own name
// (<name>.toc, or a flavor's <name>_Forever.toc or <name>-Classic.toc). All bytes are checked before
// writing anything, one file at a time, and identical installed files keep their modification dates. A
// record next to the cache lets a later launch with every file in place skip the archive entirely.
BOOL sp_addon_download(NSString *cache, NSString *game, NSURL *url, NSString *sha256,
                       NSArray<NSString *> *names, SPFetch fetch, NSString *_Nullable *_Nonnull line);
NS_ASSUME_NONNULL_END
