#import "spaddons.h"
#include <CommonCrypto/CommonDigest.h>
#include <zlib.h>


// Ceilings, sized with headroom over the largest pinned package (OpenMap's Forever build: a 226 MB ZIP,
// 589 MB unpacked, 3,751 files, its largest 5.6 MB). The whole archive must match its pinned digest
// before any of this is read, so they bound work, not trust. Memory stays near one file's size: the ZIP
// is read mapped, and each entry is inflated, checked, and dropped on its own (the old installer held
// every unpacked file at once, which a 589 MB package can't afford on a phone).
static const NSUInteger sp_zip_max = 512 * 1024 * 1024, sp_unpacked_max = 1024 * 1024 * 1024,
                        sp_file_max = 16 * 1024 * 1024, sp_entries_max = 16384;

static NSString *sha256_hex(NSData *data) {
    CC_SHA256_CTX ctx;
    CC_SHA256_Init(&ctx);
    // In slices: CC_LONG is 32-bit, and a mapped file is read page by page as it's hashed.
    for (NSUInteger at = 0; at < data.length; at += 1 << 26)
        CC_SHA256_Update(&ctx, (const uint8_t *)data.bytes + at, (CC_LONG)MIN((NSUInteger)1 << 26, data.length - at));
    uint8_t digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256_Final(digest, &ctx);
    NSMutableString *hex = [NSMutableString string];
    for (NSUInteger i = 0; i < sizeof digest; i++) [hex appendFormat:@"%02x", digest[i]];
    return hex;
}

static BOOL matches(NSData *data, NSString *sha) {
    return data && data.length <= sp_zip_max && [sha256_hex(data) isEqual:sha];
}

// One file of the archive, from its central directory entry, with where its data starts.
@interface SPZipEntry : NSObject {
@public
    NSString *file;
    NSUInteger start, packed, plain, method;
    uint32_t crc;
}
@end
@implementation SPZipEntry
@end

// A folder's TOC: <name>/<name>.toc, or a flavor's own, <name>/<name>_Forever.toc or <name>/<name>-Classic.toc
// (Questie's QuestieTrace ships only those).
static BOOL is_toc(NSString *file, NSString *name) {
    NSString *prefix = [name stringByAppendingString:@"/"];
    if (![file hasPrefix:prefix] || ![file hasSuffix:@".toc"]) return NO;
    NSString *leaf = [file substringFromIndex:prefix.length];
    if ([leaf containsString:@"/"] || ![leaf hasPrefix:name]) return NO;
    NSString *rest = [leaf substringWithRange:NSMakeRange(name.length, leaf.length - name.length - 4)];
    return !rest.length || [rest hasPrefix:@"_"] || [rest hasPrefix:@"-"];
}

// The publisher's ZIP uses deflate and data descriptors, so sizes come from the central directory,
// rather than the local headers. No ZIP64, encryption, links, or paths outside the named addon folders.
// This reads the directory only; inflate_entry reads each file's bytes.
static NSArray<SPZipEntry *> *zip_entries(NSData *zip, NSArray<NSString *> *names) {
    const uint8_t *p = zip.bytes;
    NSUInteger size = zip.length;
    if (size < 22) return nil;
    uint32_t (^le)(NSUInteger, NSUInteger) = ^uint32_t(NSUInteger off, NSUInteger count) {
        uint32_t n = 0;
        for (NSUInteger i = 0; i < count; i++) n |= (uint32_t)p[off + i] << (8 * i);
        return n;
    };
    NSUInteger end = size - 22;
    while (le(end, 4) != 0x06054b50 || end + 22 + le(end + 20, 2) != size) {
        if (end == 0 || size - end > 65557) return nil;
        end--;
    }
    NSUInteger count = le(end + 10, 2), at = le(end + 16, 4), length = le(end + 12, 4);
    if (le(end + 4, 2) || le(end + 6, 2) || le(end + 8, 2) != count ||
        count == 0 || count > sp_entries_max || at > end || length != end - at) return nil;
    NSMutableArray<SPZipEntry *> *entries = [NSMutableArray array];
    NSMutableSet<NSString *> *seen = [NSMutableSet set];
    NSUInteger total = 0;
    for (NSUInteger i = 0; i < count; i++) {
        if (at > end || end - at < 46 || le(at, 4) != 0x02014b50) return nil;
        NSUInteger flags = le(at + 8, 2), method = le(at + 10, 2);
        uint32_t crc = le(at + 16, 4);
        NSUInteger packed = le(at + 20, 4), plain = le(at + 24, 4), n = le(at + 28, 2);
        NSUInteger next = at + 46 + n + le(at + 30, 2) + le(at + 32, 2), local = le(at + 42, 4);
        // Bits 1–2 are deflate compression hints, bit 3 a data descriptor, and bit 11 UTF-8 names.
        if (next > end || flags & ~0x80e || (method != 0 && method != 8) ||
            le(at + 34, 2) || ((le(at + 38, 4) >> 16) & 0170000) == 0120000) return nil;
        NSString *path = [[NSString alloc] initWithBytes:p + at + 46 length:n encoding:NSUTF8StringEncoding];
        at = next;
        if (!path.length || [path containsString:@"\\"] || [path containsString:@"\0"]) return nil;
        BOOL directory = [path hasSuffix:@"/"];
        NSString *file = directory ? [path substringToIndex:path.length - 1] : path;
        NSArray<NSString *> *parts = [file componentsSeparatedByString:@"/"];
        if (![names containsObject:parts.firstObject] || (!directory && parts.count < 2)) return nil;
        for (NSString *part in parts) if (!part.length || [part isEqual:@"."] || [part isEqual:@".."]) return nil;
        if (directory) continue;
        total += plain;
        if (total > sp_unpacked_max || plain > sp_file_max || [seen containsObject:file] ||
            local > size || size - local < 30 || le(local, 4) != 0x04034b50) return nil;
        NSUInteger start = local + 30 + le(local + 26, 2) + le(local + 28, 2);
        if (start > size || packed > size - start || (method == 0 && packed != plain)) return nil;
        [seen addObject:file];
        SPZipEntry *e = [SPZipEntry new];
        e->file = file; e->start = start; e->packed = packed; e->plain = plain; e->method = method; e->crc = crc;
        [entries addObject:e];
    }
    if (at != end) return nil;
    for (NSString *name in names) {
        BOOL toc = NO;
        for (SPZipEntry *e in entries) if (is_toc(e->file, name)) { toc = YES; break; }
        if (!toc) return nil;
    }
    return [entries sortedArrayUsingComparator:^NSComparisonResult(SPZipEntry *a, SPZipEntry *b) {
        return [a->file compare:b->file];
    }];
}

// One entry's bytes, inflated and checked against its size and CRC; nil when they don't match.
static NSData *inflate_entry(NSData *zip, SPZipEntry *e) {
    const uint8_t *p = zip.bytes;
    NSMutableData *out = [NSMutableData dataWithLength:MAX(e->plain, 1)];
    if (e->method == 0) {
        if (e->plain) memcpy(out.mutableBytes, p + e->start, e->plain);
    } else {
        z_stream z = {0};
        if (inflateInit2(&z, -MAX_WBITS) != Z_OK) return nil;
        z.next_in = (Bytef *)p + e->start; z.avail_in = (uInt)e->packed;
        z.next_out = out.mutableBytes; z.avail_out = (uInt)out.length;
        int status = inflate(&z, Z_FINISH);
        BOOL valid = status == Z_STREAM_END && z.total_out == e->plain && z.total_in == e->packed;
        inflateEnd(&z);
        if (!valid) return nil;
    }
    out.length = e->plain;
    if (crc32(0, out.bytes, (uInt)out.length) != e->crc) return nil;
    return out;
}

// What a finished install left: the package's digest and size, then each file's size and path. A launch
// whose cache and files still match it touches nothing else, so OpenMap's 589 MB aren't reread and
// inflated every start; a missing or resized file, or a changed cache, falls back to the full check.
static NSString *install_record(NSString *sha, NSUInteger zipSize, NSArray<SPZipEntry *> *entries) {
    NSMutableString *s = [NSMutableString stringWithFormat:@"%@\n%lu\n", sha, (unsigned long)zipSize];
    for (SPZipEntry *e in entries) [s appendFormat:@"%lu\t%@\n", (unsigned long)e->plain, e->file];
    return s;
}

static BOOL still_installed(NSString *record, NSString *cache, NSString *sha, NSString *root) {
    NSString *saved = [NSString stringWithContentsOfFile:record encoding:NSUTF8StringEncoding error:nil];
    NSArray<NSString *> *lines = [saved componentsSeparatedByString:@"\n"];
    NSFileManager *fm = NSFileManager.defaultManager;
    if (lines.count < 3 || ![lines[0] isEqual:sha]) return NO;
    if ([[fm attributesOfItemAtPath:cache error:nil] fileSize] != (unsigned long long)lines[1].longLongValue) return NO;
    for (NSUInteger i = 2; i < lines.count; i++) {
        if (!lines[i].length) continue;
        NSArray<NSString *> *f = [lines[i] componentsSeparatedByString:@"\t"];
        if (f.count != 2) return NO;
        NSDictionary *a = [fm attributesOfItemAtPath:[root stringByAppendingPathComponent:f[1]] error:nil];
        if (![a[NSFileType] isEqual:NSFileTypeRegular] || a.fileSize != (unsigned long long)f[0].longLongValue) return NO;
    }
    return YES;
}

// One package: `label` names it in the launcher's log.
static BOOL install_package(NSString *label, NSString *cache, NSString *game, NSURL *url, NSString *sha256,
                            NSArray<NSString *> *names, SPFetch fetch, NSString **line) {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSString *root = [game.stringByResolvingSymlinksInPath stringByAppendingPathComponent:@"Interface/AddOns"];
    // One record per game: the caches are shared, and Questie's one ZIP installs into four games.
    NSString *record = [cache stringByAppendingFormat:@".%@.installed", game.lastPathComponent];
    if (still_installed(record, cache, sha256, root)) {
        *line = [NSString stringWithFormat:@"addons: %@ cached, up to date", label];
        return YES;
    }
    NSString *problem = nil;
    NSData *zip = [NSData dataWithContentsOfFile:cache options:NSDataReadingMappedIfSafe error:nil];
    BOOL downloaded = !matches(zip, sha256);
    if (downloaded) zip = fetch(url, NSMakeRange(0, 0), &problem);
    if (!matches(zip, sha256)) {
        *line = [NSString stringWithFormat:@"addons: %@ unavailable (%@); will retry next launch", label, problem ?: @"package checksum mismatch"];
        return NO;
    }
    NSArray<SPZipEntry *> *entries = zip_entries(zip, names);
    BOOL whole = entries != nil;
    // Every file is checked before any is written, so a bad package leaves the game as it was. One at a
    // time: each is inflated, checked, and dropped.
    for (SPZipEntry *e in entries) @autoreleasepool { if (!inflate_entry(zip, e)) { whole = NO; break; } }
    if (!whole) { *line = [NSString stringWithFormat:@"addons: %@ package is invalid", label]; return NO; }
    if (downloaded) {
        [fm createDirectoryAtPath:cache.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:nil];
        if (![zip writeToFile:cache atomically:YES]) { *line = [NSString stringWithFormat:@"addons: couldn't cache %@", label]; return NO; }
        // From here, the mapped cache rather than the download's copy in memory.
        zip = [NSData dataWithContentsOfFile:cache options:NSDataReadingMappedIfSafe error:nil];
        if (!matches(zip, sha256)) { *line = [NSString stringWithFormat:@"addons: couldn't cache %@", label]; return NO; }
    }
    for (SPZipEntry *e in entries) {
        // Check every component before writing. Resolving a whole path misses links when the leaf
        // doesn't exist yet, precisely the case on a first install or when repairing a missing file.
        NSString *path = game;
        for (NSString *part in [[@"Interface/AddOns" stringByAppendingPathComponent:e->file] componentsSeparatedByString:@"/"]) {
            path = [path stringByAppendingPathComponent:part];
            if ([[fm attributesOfItemAtPath:path error:nil][NSFileType] isEqual:NSFileTypeSymbolicLink]) {
                *line = [NSString stringWithFormat:@"addons: %@ destination contains a symbolic link", label]; return NO;
            }
        }
    }
    NSUInteger written = 0;
    for (SPZipEntry *e in entries) @autoreleasepool {
        NSString *dest = [root stringByAppendingPathComponent:e->file];
        NSData *bytes = inflate_entry(zip, e);
        if (!bytes) { *line = [NSString stringWithFormat:@"addons: %@ package is invalid", label]; return NO; }
        // Unchanged files keep their dates: a size check first, so most comparisons read nothing.
        if ([[fm attributesOfItemAtPath:dest error:nil] fileSize] == e->plain &&
            [[NSData dataWithContentsOfFile:dest options:NSDataReadingMappedIfSafe error:nil] isEqual:bytes]) continue;
        [fm createDirectoryAtPath:dest.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:nil];
        if (![bytes writeToFile:dest atomically:YES]) {
            *line = [NSString stringWithFormat:@"addons: couldn't write %@", e->file]; return NO;
        }
        written++;
    }
    [install_record(sha256, zip.length, entries) writeToFile:record atomically:YES encoding:NSUTF8StringEncoding error:nil];
    *line = [NSString stringWithFormat:@"addons: %@ %@, wrote %lu files", label, downloaded ? @"downloaded" : @"cached", (unsigned long)written];
    return YES;
}

BOOL sp_addon_download(NSString *cache, NSString *game, NSURL *url, NSString *sha256,
                       NSArray<NSString *> *names, SPFetch fetch, NSString **line) {
    return install_package(@"Bagnon", cache, game, url, sha256, names, fetch, line);
}

// The default addons, each pinned to one publisher file by URL and SHA-256 (keep the two together when
// updating a pin), for the flavors its own TOCs list. Checked 2026-12-06: every TOC here lists Forever's
// 16001; the five-flavor ones list Classic Era's 11509, Anniversary's 20506, MoP Classic's 50504, and
// Retail's 120105 too.
static NSArray<NSDictionary *> *sp_default_addons(void) {
    NSArray *five = @[@"classic_era", @"anniversary", @"classic", @"retail", @"forever"];
    return @[
        // CurseForge file 9546609, published by Jaliborc.
        @{@"label": @"Bagnon", @"file": @"Bagnon-12.1.9.zip",
          @"url": @"https://edge.forgecdn.net/files/9546/609/Bagnon-12.1.9.zip",
          @"sha256": @"18d274f99ff3ca02cb73947b5e36c13fea555fb5a65f2bfc443e064ac15c0847",
          @"names": @[@"BagBrother", @"Bagnon", @"Bagnon_Bank", @"Bagnon_Config", @"Bagnon_GuildBank"], @"flavors": five},
        // CurseForge file 9950251 (Auctionator 358).
        @{@"label": @"Auctionator", @"file": @"Auctionator-358.zip",
          @"url": @"https://edge.forgecdn.net/files/9950/251/Auctionator-358.zip",
          @"sha256": @"32069dccc7d69e2398a1f601a7f45b90d20fee93b4fc16e2637757851e42853d",
          @"names": @[@"Auctionator"], @"flavors": five},
        // CurseForge file 9945198 (HealBot Continued 26.12.01).
        @{@"label": @"HealBot", @"file": @"HealBot_26.12.01.zip",
          @"url": @"https://edge.forgecdn.net/files/9945/198/HealBot_26.12.01.zip",
          @"sha256": @"8f9ba23f6b503762bf0f20988ffb7e7b771f91343e62f196943ed22356e45f40",
          @"names": @[@"HealBot", @"HealBot_ExtraSkins", @"HealBot_Tips"], @"flavors": five},
        // RestedXP's own GitHub release (RestedXP/RXPGuides v4.11.42): the free addon and its free guides.
        @{@"label": @"RestedXP Guides", @"file": @"RXPGuides-v4.11.42.zip",
          @"url": @"https://github.com/RestedXP/RXPGuides/releases/download/v4.11.42/RXPGuides-v4.11.42.zip",
          @"sha256": @"13a80aba7edcbaa7252477f4f9fc07f52bee8649b996bb8cf115cefb82c3376d",
          @"names": @[@"RXPGuides"], @"flavors": five},
        // CurseForge file 10080907 (OneForAll - Forever 6.10.0, by Smoergi): Forever only.
        @{@"label": @"OneForAll", @"file": @"OneForAll-6.10.0.zip",
          @"url": @"https://edge.forgecdn.net/files/10080/907/OneForAll-6.10.0.zip",
          @"sha256": @"5d1af792cd9e16d8f606b4b7972c4e649f73ee40da40d333e779dd60c6ac464b",
          @"names": @[@"OneForAll"], @"flavors": @[@"forever"]},
        // CurseForge file 10108681 (Layer-Swap 1.14.75, by Adam5288): one zip whose TOCs list Forever,
        // Classic Era, and Anniversary. /ls swaps layer; it hosts swaps for others from login until
        // turned off. Its license allows installing, not redistributing, so each device fetches the
        // author's file from CurseForge.
        @{@"label": @"Layer-Swap", @"file": @"LayerSwap-1.14.75.zip",
          @"url": @"https://edge.forgecdn.net/files/10108/681/LayerSwap-1.14.75.zip",
          @"sha256": @"fce733ebd7dd018ad1b9fa8ad3a155eea9745342b0f0323bd9ed6c304ab8cc67",
          @"names": @[@"LayerSwap"], @"flavors": @[@"classic_era", @"anniversary", @"forever"]},
        // CurseForge file 10116096 (BetterSwingTimer v0.1.30-forever, by MrGank): Forever only, a
        // visual layer over Forever's native swing timer. All rights reserved, so each device fetches
        // the author's file from CurseForge.
        @{@"label": @"BetterSwingTimer", @"file": @"BetterSwingTimer-v0.1.30-forever.zip",
          @"url": @"https://edge.forgecdn.net/files/10116/96/BetterSwingTimer-v0.1.30-forever.zip",
          @"sha256": @"017713682e3efa1e9bcc7fd854ce78cdc0513a9517c91dc38468806120686c25",
          @"names": @[@"BetterSwingTimer"], @"flavors": @[@"forever"]},
        // CurseForge file 10015310 (Hide Quest Tracker 1.0.1): Forever only. Hides the default quest
        // objectives tracker; /hqt (a chat shortcut) toggles it. All rights reserved, so each device
        // fetches the author's file from CurseForge.
        @{@"label": @"Hide Quest Tracker", @"file": @"HideQuestTracker1.0.1.zip",
          @"url": @"https://edge.forgecdn.net/files/10015/310/HideQuestTracker1.0.1.zip",
          @"sha256": @"d9f7b13f92353ebebd925701a54be9132ae67aa24b130aa65b1c009770e1d7af",
          @"names": @[@"HideQuestTracker"], @"flavors": @[@"forever"]},
        // CurseForge file 10171712 (SpellActivationOverlay 3.1.4, Forever build, by Ennvina, MIT):
        // proc alerts around the character, like later expansions' spell activation overlays.
        @{@"label": @"SpellActivationOverlay", @"file": @"SpellActivationOverlay-3.1.4-forever.zip",
          @"url": @"https://edge.forgecdn.net/files/10171/712/SpellActivationOverlay-3.1.4-forever.zip",
          @"sha256": @"c86c33fe2617366b17071df40b198f53b479309399e4807529a36d76a8a2e3a0",
          @"names": @[@"SpellActivationOverlay"], @"flavors": @[@"forever"]},
        // CurseForge file 10087502 (ShieldBoard 1.6.2, by Billie_Jeanne, MIT): Forever only; /sboard.
        @{@"label": @"ShieldBoard", @"file": @"ShieldBoard-1.6.2.zip",
          @"url": @"https://edge.forgecdn.net/files/10087/502/ShieldBoard-1.6.2.zip",
          @"sha256": @"b838870fde9aa79595699c62fec7022f4030a9c9352b77598270d033e7e3f65a",
          @"names": @[@"ShieldBoard"], @"flavors": @[@"forever"]},
        // CurseForge file 9791446 (Arcane Blast Bar 1.1, by Zixlar): Forever only; /abb. All rights
        // reserved, so each device fetches the author's file from CurseForge.
        @{@"label": @"Arcane Blast Bar", @"file": @"ArcaneBlastBar-1.1.zip",
          @"url": @"https://edge.forgecdn.net/files/9791/446/ArcaneBlastBar-1.1.zip",
          @"sha256": @"56c50f8c4109633ccc531cd913dd8ab7d0ee4d0dd8c9b8e529de78ed3e762ff2",
          @"names": @[@"ArcaneBlastBar"], @"flavors": @[@"forever"]},
        // CurseForge file 9957885 (Right click mage scrolls 1.0.1, by prokn4h, MIT): Forever only;
        // right-click a mage scroll to comprehend it.
        @{@"label": @"Right Click Mage Scrolls", @"file": @"RightClickMageScrolls-1.0.1.zip",
          @"url": @"https://edge.forgecdn.net/files/9957/885/RightClickMageScrolls-1.0.1.zip",
          @"sha256": @"dd915aa69cff80fe8af8f4016c239fce5ef6f770c1ec13fccaa78f33c3ec1559",
          @"names": @[@"RightClickMageScrolls"], @"flavors": @[@"forever"]},
        // CurseForge file 10189522 (Questie v12.19.1, GPLv3): one zip whose TOCs cover Classic Era
        // (11509), TBC Anniversary (20506), MoP Classic (50504), and Forever (16001); none for Retail.
        // QuestieTrace is its companion folder and ships in the same zip.
        @{@"label": @"Questie", @"file": @"Questie-v12.19.1.zip",
          @"url": @"https://edge.forgecdn.net/files/10189/522/Questie-v12.19.1.zip",
          @"sha256": @"3285e91c5d96f8b12f36fb4bce59e7fc3019deaf21fecc66b5c4082c1cdf1ba5",
          @"names": @[@"Questie", @"QuestieTrace"], @"flavors": @[@"classic_era", @"anniversary", @"classic", @"forever"]},
        // CurseForge files 10052842 and 10052848 (OpenMap v0.8.17, by jigrobbulus, MIT): a seamless,
        // zoomable world map; /openmap. The author ships one zip per game, so Forever and Retail each
        // get their own (TOCs 16001 and 120105), under the same folder name.
        @{@"label": @"OpenMap", @"file": @"OpenMap-v0.8.17-forever.zip",
          @"url": @"https://edge.forgecdn.net/files/10052/842/OpenMap-v0.8.17-forever.zip",
          @"sha256": @"475a4fd1e8409d91e769068452ed0053d74726df003b23534c064250e5afafee",
          @"names": @[@"OpenMap"], @"flavors": @[@"forever"]},
        @{@"label": @"OpenMap", @"file": @"OpenMap-v0.8.17-retail.zip",
          @"url": @"https://edge.forgecdn.net/files/10052/848/OpenMap-v0.8.17-retail.zip",
          @"sha256": @"489df8a177be1e60180c3d42f8268a778550bd1379f36cd88d04a003a8269243",
          @"names": @[@"OpenMap"], @"flavors": @[@"retail"]},
    ];
}

NSString *sp_default_addons_place(NSString *cache, NSString *game, NSString *flavor, SPFetch fetch) {
    NSMutableArray<NSString *> *lines = [NSMutableArray array];
    for (NSDictionary *a in sp_default_addons()) {
        if (![a[@"flavors"] containsObject:flavor]) continue;
        NSString *line = nil;
        install_package(a[@"label"], [cache stringByAppendingPathComponent:a[@"file"]], game,
                        [NSURL URLWithString:a[@"url"]], a[@"sha256"], a[@"names"], fetch, &line);
        if (line) [lines addObject:line];
    }
    return lines.count ? [lines componentsJoinedByString:@"\n"] : @"addons: no default addons for this game";
}
