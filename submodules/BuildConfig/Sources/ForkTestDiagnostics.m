#import <BuildConfig/BuildConfig.h>

#import <dlfcn.h>
#import <mach-o/dyld.h>
#import <objc/runtime.h>

static NSString *ForkTestProfileGroups(NSURL *bundleURL) {
    NSData *data = [NSData dataWithContentsOfURL:[bundleURL URLByAppendingPathComponent:@"embedded.mobileprovision"]];
    if (data == nil) {
        return @"профиля нет";
    }
    NSString *text = [[NSString alloc] initWithData:data encoding:NSISOLatin1StringEncoding] ?: @"";
    NSRange start = [text rangeOfString:@"<plist"];
    NSRange end = [text rangeOfString:@"</plist>" options:NSBackwardsSearch];
    if (start.location == NSNotFound || end.location == NSNotFound || start.location >= end.location) {
        return @"профиль не читается";
    }
    NSRange range = NSMakeRange(start.location, NSMaxRange(end) - start.location);
    NSData *plist = [[text substringWithRange:range] dataUsingEncoding:NSUTF8StringEncoding];
    id root = plist != nil ? [NSPropertyListSerialization propertyListWithData:plist options:0 format:nil error:nil] : nil;
    id entitlements = [root isKindOfClass:NSDictionary.class] ? root[@"Entitlements"] : nil;
    id value = [entitlements isKindOfClass:NSDictionary.class] ? entitlements[@"com.apple.security.application-groups"] : nil;
    NSArray *groups = [value isKindOfClass:NSArray.class] ? (NSArray *)value : @[];
    return groups.count != 0 ? [groups componentsJoinedByString:@", "] : @"групп нет";
}

static NSString *ForkTestAccountState(NSString *containerPath, NSString *folder) {
    NSString *root = [containerPath stringByAppendingPathComponent:folder];
    if (![NSFileManager.defaultManager fileExistsAtPath:root]) {
        return @"папки нет";
    }
    NSString *state = [root stringByAppendingPathComponent:@"accounts-metadata/atomic-state"];
    return [NSFileManager.defaultManager fileExistsAtPath:state] ? @"есть" : @"папка есть, учётной записи нет";
}

/// The library that answers containerURLForSecurityApplicationGroupIdentifier: Foundation, unless something replaced it.
static NSString *ForkTestContainerProvider(void) {
    IMP implementation = class_getMethodImplementation(NSFileManager.class, @selector(containerURLForSecurityApplicationGroupIdentifier:));
    Dl_info info;
    if (implementation == NULL || dladdr((const void *)implementation, &info) == 0 || info.dli_fname == NULL) {
        return @"неизвестно";
    }
    return [NSString stringWithFormat:@"%s", info.dli_fname].lastPathComponent;
}

/// Images loaded from the app bundle that are neither the executable nor one of the app's own frameworks.
static NSString *ForkTestInjectedLibraries(void) {
    NSMutableArray<NSString *> *names = [[NSMutableArray alloc] init];
    NSString *executable = NSBundle.mainBundle.executablePath.lastPathComponent;
    uint32_t count = _dyld_image_count();
    for (uint32_t index = 0; index < count; index++) {
        const char *imageName = _dyld_get_image_name(index);
        if (imageName == NULL) {
            continue;
        }
        NSString *path = [NSString stringWithFormat:@"%s", imageName];
        NSString *name = path.lastPathComponent;
        if (![path containsString:@"/Bundle/Application/"] || [name isEqualToString:executable] || [name hasSuffix:@"Framework"]) {
            continue;
        }
        [names addObject:name];
    }
    return names.count != 0 ? [names componentsJoinedByString:@", "] : @"нет";
}

NSString *ForkTestStorageReport(NSString *group, NSString *path) {
    NSURL *bundleURL = NSBundle.mainBundle.bundleURL;
    NSMutableArray<NSString *> *lines = [[NSMutableArray alloc] init];
    [lines addObject:[NSString stringWithFormat:@"процесс: %@", NSBundle.mainBundle.bundleIdentifier ?: @"?"]];
    [lines addObject:[NSString stringWithFormat:@"выбранная группа: %@", group]];
    NSString *classification = path == nil ? @"нет" : [path containsString:@"/Shared/AppGroup/"] ? @"общая" : @"личная";
    if (path != nil) {
        // The start of the folder's random name is enough to compare the app with its extensions.
        NSString *folder = path.lastPathComponent;
        [lines addObject:[NSString stringWithFormat:@"папка: %@, %@", classification, [folder substringToIndex:MIN((NSUInteger)8, folder.length)]]];
        [lines addObject:[NSString stringWithFormat:@"данные теста: %@", ForkTestAccountState(path, @"telegram-data-forktest")]];
        [lines addObject:[NSString stringWithFormat:@"данные Jerkgram рядом: %@", ForkTestAccountState(path, @"telegram-data")]];
    } else {
        [lines addObject:[NSString stringWithFormat:@"папка: %@", classification]];
    }
    [lines addObject:[NSString stringWithFormat:@"группы в профиле: %@", ForkTestProfileGroups(bundleURL)]];
    NSURL *containingApp = bundleURL.URLByDeletingLastPathComponent.URLByDeletingLastPathComponent;
    if ([bundleURL.pathExtension isEqualToString:@"appex"] && [containingApp.pathExtension isEqualToString:@"app"]) {
        [lines addObject:[NSString stringWithFormat:@"приложение: %@", ForkTestProfileGroups(containingApp)]];
    }
    NSURL *extensions = NSBundle.mainBundle.builtInPlugInsURL;
    for (NSURL *extension in [NSFileManager.defaultManager contentsOfDirectoryAtURL:extensions ?: bundleURL includingPropertiesForKeys:nil options:0 error:nil]) {
        if ([extension.pathExtension isEqualToString:@"appex"]) {
            [lines addObject:[NSString stringWithFormat:@"%@: %@", extension.lastPathComponent, ForkTestProfileGroups(extension)]];
        }
    }
    [lines addObject:[NSString stringWithFormat:@"папку выдаёт: %@", ForkTestContainerProvider()]];
    [lines addObject:[NSString stringWithFormat:@"добавленные библиотеки: %@", ForkTestInjectedLibraries()]];
    return [lines componentsJoinedByString:@"\n"];
}
