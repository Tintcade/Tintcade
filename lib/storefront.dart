import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'epic.dart' show epicArt;
import 'platform.dart' show PlatformExceptionText;
import 'paths.dart' show storeCacheDir;
import 'steam.dart'
    show OverlayBlock, cleanDescription, steamTitleKey, wideUrl;
import 'web.dart';

part 'storefront/browse.dart';
part 'storefront/calendar.dart';
part 'storefront/client.dart';
part 'storefront/community.dart';
part 'storefront/kept.dart';
part 'storefront/models.dart';
part 'storefront/more.dart';
part 'storefront/parse.dart';

final storefront = Storefront(folder: storeCacheDir);
