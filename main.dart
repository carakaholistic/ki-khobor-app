/*001*/ // === [01] IMPORTS: Core Dart, Flutter UI, HTTP, Offline Storage, Audio TTS, Fonts & Link Launcher ===
/*002*/ import 'dart:async';
/*003*/ import 'dart:convert';
/*004*/ import 'package:flutter/foundation.dart' show kIsWeb;
/*005*/ import 'package:flutter/material.dart';
/*006*/ import 'package:flutter/services.dart';
/*007*/ import 'package:flutter_tts/flutter_tts.dart';
/*008*/ import 'package:google_fonts/google_fonts.dart';
/*009*/ import 'package:http/http.dart' as http;
/*010*/ import 'package:shared_preferences/shared_preferences.dart';
/*011*/ import 'package:url_launcher/url_launcher.dart';

/*013*/ // === [02] APP CONSTANTS & URLS: Feed, Version Check, Web App, APK Download & Limits (Zero API Keys Here) ===
/*014*/ const int kAppBuildNumber = int.fromEnvironment('APP_BUILD_NUMBER', defaultValue: 1);
/*015*/ const String kFeedUrl = 'https://carakaholistic.github.io/ki-khobor/feed.json';
/*016*/ const String kVersionCheckUrl = 'https://carakaholistic.github.io/ki-khobor-app/version.json';
/*017*/ const String kWebAppUrl = 'https://carakaholistic.github.io/ki-khobor-app/';
/*018*/ const String kApkDownloadUrl = 'https://github.com/carakaholistic/ki-khobor-app/releases/latest/download/ki-khobor.apk';
const String kPortalSyncUrl = String.fromEnvironment('PORTAL_SYNC_URL', defaultValue: '');
/*019*/ const String kBookmarksKey = 'ki_khobor_bookmarks_v1';
/*020*/ const String kCustomPortalsKey = 'ki_khobor_custom_portals_v1';
/*021*/ const int kBookmarkExpireMs = 24 * 60 * 60 * 1000;
/*022*/ const int kHomeMaxAgeHours = 36;
/*023*/ const List<String> kBlockedDomains = ['.bd', 'prothomalo.com', 'bdnews24.com', 'thedailystar.net', 'jugantor.com', 'kalerkantho.com', 'ittefaq.com.bd', 'samakal.com', 'dhakatribune.com'];

/*025*/ // === [03] TEAL & GOLD COLOR PALETTE: High-Contrast Theme for Smartphone & Android TV ===
/*026*/ class KiColors {
/*027*/   static const Color bgDeepTeal = Color(0xFF031F1E);
/*028*/   static const Color surfaceTeal = Color(0xFF073332);
/*029*/   static const Color surfaceFocusTeal = Color(0xFF0E4F4D);
/*030*/   static const Color appBarTeal = Color(0xFF042A29);
/*031*/   static const Color goldBright = Color(0xFFF5C84C);
/*032*/   static const Color goldAntique = Color(0xFFD4AF37);
/*033*/   static const Color goldSoft = Color(0xFFFFF7E0);
/*034*/   static const Color tealTextSoft = Color(0xFFC2EAE6);
/*035*/   static const Color borderTeal = Color(0xFF145957);
/*036*/ }

/*038*/ // === [04] APP ENTRY POINT ===
/*039*/ void main() {
/*040*/   WidgetsFlutterBinding.ensureInitialized();
/*041*/   runApp(const KiKhoborApp());
/*042*/ }

/*044*/ // === [05] DATA MODELS: News Article & Offline Bookmark Record ===
/*045*/ class NewsArticle {
/*046*/   final String id;
/*047*/   final String headline;
/*048*/   final String source;
/*049*/   final String lang;
/*050*/   final String publishedAt;
/*051*/   final String gist;
/*052*/   final String fullText;
/*053*/   final String canonicalUrl;
/*054*/   NewsArticle({
/*055*/     required this.id,
/*056*/     required this.headline,
/*057*/     required this.source,
/*058*/     required this.lang,
/*059*/     required this.publishedAt,
/*060*/     required this.gist,
/*061*/     required this.fullText,
/*062*/     required this.canonicalUrl,
/*063*/   });
/*064*/   bool isWithin36Hours() {
/*065*/     final dt = DateTime.tryParse(publishedAt)?.toUtc();
/*066*/     if (dt == null) return false;
/*067*/     final diffHours = DateTime.now().toUtc().difference(dt).inMinutes / 60.0;
/*068*/     return diffHours >= -2.0 && diffHours <= kHomeMaxAgeHours;
/*069*/   }
/*070*/   factory NewsArticle.fromJson(Map<String, dynamic> j) => NewsArticle(
/*071*/         id: (j['id'] ?? '').toString(),
/*072*/         headline: (j['headline'] ?? '').toString(),
/*073*/         source: (j['source'] ?? '').toString(),
/*074*/         lang: (j['lang'] ?? 'en').toString().toLowerCase(),
/*075*/         publishedAt: (j['published_at'] ?? '').toString(),
/*076*/         gist: (j['gist'] ?? '').toString(),
/*077*/         fullText: (j['full_text'] ?? '').toString(),
/*078*/         canonicalUrl: (j['canonical_url'] ?? '').toString(),
/*079*/       );
/*080*/   Map<String, dynamic> toJson() => {
/*081*/         'id': id,
/*082*/         'headline': headline,
/*083*/         'source': source,
/*084*/         'lang': lang,
/*085*/         'published_at': publishedAt,
/*086*/         'gist': gist,
/*087*/         'full_text': fullText,
/*088*/         'canonical_url': canonicalUrl,
/*089*/       };
/*090*/ }
/*091*/ class BookmarkRecord {
/*092*/   final NewsArticle article;
/*093*/   final int clickedAtMs;
/*094*/   final bool isPinned;
/*095*/   BookmarkRecord({
/*096*/     required this.article,
/*097*/     required this.clickedAtMs,
/*098*/     required this.isPinned,
/*099*/   });
/*100*/   factory BookmarkRecord.fromJson(Map<String, dynamic> j) => BookmarkRecord(
/*101*/         article: NewsArticle.fromJson(j['article'] as Map<String, dynamic>),
/*102*/         clickedAtMs: (j['clicked_at_ms'] ?? 0) as int,
/*103*/         isPinned: (j['is_pinned'] ?? false) as bool,
/*104*/       );
/*105*/   Map<String, dynamic> toJson() => {
/*106*/         'article': article.toJson(),
/*107*/         'clicked_at_ms': clickedAtMs,
/*108*/         'is_pinned': isPinned,
/*109*/       };
/*110*/   BookmarkRecord copyWith({bool? isPinned}) => BookmarkRecord(
/*111*/         article: article,
/*112*/         clickedAtMs: clickedAtMs,
/*113*/         isPinned: isPinned ?? this.isPinned,
/*114*/       );
/*115*/ }

/*117*/ // === [06] OFFLINE BOOKMARK STORAGE: Auto-Save, 24-Hour Expiry, Heart Pin & Permanent Delete ===
/*118*/ class BookmarkStore {
/*119*/   static Future<List<BookmarkRecord>> loadAndPurgeExpired() async {
/*120*/     final prefs = await SharedPreferences.getInstance();
/*121*/     final raw = prefs.getString(kBookmarksKey);
/*122*/     if (raw == null || raw.isEmpty) return [];
/*123*/     try {
/*124*/       final list = (jsonDecode(raw) as List).map((e) => BookmarkRecord.fromJson(e as Map<String, dynamic>)).toList();
/*125*/       final now = DateTime.now().millisecondsSinceEpoch;
/*126*/       final valid = list.where((b) => b.isPinned || (now - b.clickedAtMs) <= kBookmarkExpireMs).toList();
/*127*/       if (valid.length != list.length) {
/*128*/         await _saveAll(valid);
/*129*/       }
/*130*/       valid.sort((a, b) => b.clickedAtMs.compareTo(a.clickedAtMs));
/*131*/       return valid;
/*132*/     } catch (_) {
/*133*/       return [];
/*134*/     }
/*135*/   }
/*136*/   static Future<void> _saveAll(List<BookmarkRecord> list) async {
/*137*/     final prefs = await SharedPreferences.getInstance();
/*138*/     await prefs.setString(kBookmarksKey, jsonEncode(list.map((e) => e.toJson()).toList()));
/*139*/   }
/*140*/   static Future<BookmarkRecord> autoSaveOnOpen(NewsArticle article) async {
/*141*/     final list = await loadAndPurgeExpired();
/*142*/     final idx = list.indexWhere((b) => b.article.id == article.id);
/*143*/     if (idx >= 0) return list[idx];
/*144*/     final rec = BookmarkRecord(article: article, clickedAtMs: DateTime.now().millisecondsSinceEpoch, isPinned: false);
/*145*/     list.insert(0, rec);
/*146*/     await _saveAll(list);
/*147*/     return rec;
/*148*/   }
/*149*/   static Future<bool> togglePin(String articleId) async {
/*150*/     final list = await loadAndPurgeExpired();
/*151*/     final idx = list.indexWhere((b) => b.article.id == articleId);
/*152*/     if (idx < 0) return false;
/*153*/     final nextPinned = !list[idx].isPinned;
/*154*/     list[idx] = list[idx].copyWith(isPinned: nextPinned);
/*155*/     await _saveAll(list);
/*156*/     return nextPinned;
/*157*/   }
/*158*/   static Future<void> removePermanently(String articleId) async {
/*159*/     final list = await loadAndPurgeExpired();
/*160*/     list.removeWhere((b) => b.article.id == articleId);
/*161*/     await _saveAll(list);
/*162*/   }
/*163*/ }

/*165*/ // === [07] CUSTOM PORTAL MANAGER: Save Portals & Auto-Fetch With Flutter Web CORS Fallback ===
/*166*/ class CustomPortalStore {
/*167*/   static bool isBlockedHost(String url) {
/*168*/     final host = (Uri.tryParse(url)?.host ?? '').toLowerCase();
/*169*/     if (host.isEmpty) return true;
/*170*/     return kBlockedDomains.any((d) => host.endsWith(d) || host.contains(d));
/*171*/   }
/*172*/   static Future<List<String>> loadPortals() async {
/*173*/     final prefs = await SharedPreferences.getInstance();
/*174*/     return prefs.getStringList(kCustomPortalsKey) ?? [];
/*175*/   }
static Future<String?> addPortalUrl(String rawInput) async {
    var cleaned = rawInput.trim();
    if (cleaned.isEmpty) return 'Please enter a valid news portal or RSS link.';
    if (!cleaned.startsWith('http://') && !cleaned.startsWith('https://')) {
      cleaned = 'https://$cleaned';
    }
    final uri = Uri.tryParse(cleaned);
    if (uri == null || uri.host.isEmpty || !uri.host.contains('.')) {
      return 'Invalid URL format. Example: https://example.com/rss';
    }
    if (isBlockedHost(cleaned)) {
      return 'Bangladesh (.bd) portals are excluded by app rules.';
    }
    final discovered = await _discoverAllSectionFeeds(cleaned);
    final existing = await loadPortals();
    var added = false;
    for (final feedUrl in discovered) {
      if (!isBlockedHost(feedUrl) && !existing.contains(feedUrl)) {
        existing.add(feedUrl);
        added = true;
      }
    }
    if (added) {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(kCustomPortalsKey, existing);
    }
    unawaited(_syncFeedsAcrossDevices(uri.host.replaceFirst('www.', ''), discovered));
    return null;
  }

  static Future<List<String>> _discoverAllSectionFeeds(String portalUrl) async {
    final baseUri = Uri.parse(portalUrl);
    final host = baseUri.host.replaceFirst('www.', '');
    final validFeeds = <String>[];
    final seen = <String>{};
    bool isXmlFeed(String body) => body.contains('<item') || body.contains('<entry');

    final initialBody = await _fetchTextWithCorsFallback(portalUrl);
    if (initialBody != null && isXmlFeed(initialBody)) {
      return [portalUrl];
    }

    final candidates = <String>[];
    if (initialBody != null) {
      candidates.addAll(_extractFeedLinksFromHtml(baseUri, initialBody));
    }

    // Follow an RSS directory page (e.g. /rss or /rss-feeds) one level deep for section feeds
    final dirPages = candidates.where((u) => !u.endsWith('.xml') && (u.toLowerCase().contains('/rss') || u.toLowerCase().contains('/feed'))).take(3).toList();
    for (final dirUrl in dirPages) {
      final dirBody = await _fetchTextWithCorsFallback(dirUrl);
      if (dirBody == null) continue;
      if (isXmlFeed(dirBody)) {
        if (seen.add(dirUrl)) validFeeds.add(dirUrl);
      } else {
        candidates.addAll(_extractFeedLinksFromHtml(Uri.parse(dirUrl), dirBody));
      }
    }

    // Probe standard CMS paths if HTML exposed no links
    if (candidates.isEmpty && validFeeds.isEmpty) {
      for (final path in ['/feed/', '/rss', '/rss.xml', '/feed.xml', '/atom.xml', '/news/rss', '/index.xml']) {
        candidates.add(baseUri.resolve(path).toString());
      }
    }

    // Validate each discovered section feed (cap at 12 per portal to keep memory low)
    for (final url in candidates) {
      if (validFeeds.length >= 12) break;
      if (!seen.add(url) || isBlockedHost(url)) continue;
      final lower = url.toLowerCase();
      if (lower.contains('/comments/') || lower.contains('comment')) continue;
      final body = await _fetchTextWithCorsFallback(url);
      if (body != null && isXmlFeed(body)) {
        validFeeds.add(url);
      }
    }

    // Guaranteed fallback if portal has no public RSS feed at all
    if (validFeeds.isEmpty) {
      final isBn = initialBody != null && RegExp(r'[\u0980-\u09FF]').hasMatch(initialBody);
      final langParam = isBn ? 'hl=bn&gl=IN&ceid=IN:bn' : 'hl=en-IN&gl=IN&ceid=IN:en';
      validFeeds.add('https://news.google.com/rss/search?q=site:$host&$langParam');
    }
    return validFeeds;
  }

  static List<String> _extractFeedLinksFromHtml(Uri baseUri, String html) {
    final found = <String>[];
    final seen = <String>{};
    void addUrl(String raw) {
      final resolved = baseUri.resolve(raw.trim()).toString();
      if (resolved.startsWith('http') && !isBlockedHost(resolved) && seen.add(resolved)) {
        found.add(resolved);
      }
    }

    // Order-independent <link> tags (handles both type-before-href and href-before-type)
    for (final tag in RegExp(r'<link\b[^>]+>', caseSensitive: false).allMatches(html)) {
      final t = tag.group(0) ?? '';
      if (!RegExp(r'application/(?:rss|atom)\+xml', caseSensitive: false).hasMatch(t)) continue;
      final href = RegExp(r'''href=["']([^"']+)["']''', caseSensitive: false).firstMatch(t)?.group(1);
      if (href != null) addUrl(href);
    }

    // Anchor links pointing to RSS/Atom/XML section feeds
    for (final m in RegExp(r'''<a\b[^>]+href=["']([^"']+)["']''', caseSensitive: false).allMatches(html)) {
      final href = m.group(1) ?? '';
      final low = href.toLowerCase();
      if (low.contains('rss') || low.contains('feed') || low.contains('atom') || low.endsWith('.xml')) {
        if (!low.contains('facebook.com') && !low.contains('twitter.com') && !low.contains('youtube.com')) {
          addUrl(href);
        }
      }
    }
    return found;
  }

  static Future<void> _syncFeedsAcrossDevices(String sourceName, List<String> feedUrls) async {
    if (kPortalSyncUrl.isEmpty || feedUrls.isEmpty) return;
    try {
      final isBn = feedUrls.any((u) => u.contains('hl=bn'));
      await http.post(
        Uri.parse(kPortalSyncUrl),
        headers: {'Content-Type': 'text/plain'},
        body: jsonEncode({'name': sourceName, 'lang': isBn ? 'bn' : 'en', 'feeds': feedUrls}),
      ).timeout(const Duration(seconds: 12));
    } catch (_) {}
  }
/*197*/   static Future<String?> _fetchTextWithCorsFallback(String url) async {
/*198*/     final candidates = kIsWeb
/*199*/         ? <String>[
/*200*/             'https://api.allorigins.win/raw?url=${Uri.encodeComponent(url)}',
/*201*/             'https://corsproxy.io/?${Uri.encodeComponent(url)}',
/*202*/             url,
/*203*/           ]
/*204*/         : <String>[url];
/*205*/     for (final target in candidates) {
/*206*/       try {
/*207*/         final resp = await http.get(Uri.parse(target)).timeout(const Duration(seconds: 7));
/*208*/         if (resp.statusCode == 200 && resp.bodyBytes.isNotEmpty) {
/*209*/           return utf8.decode(resp.bodyBytes, allowMalformed: true);
/*210*/         }
/*211*/       } catch (_) {}
/*212*/     }
/*213*/     return null;
/*214*/   }
/*215*/   static Future<List<NewsArticle>> fetchArticlesFromCustomPortals() async {
/*216*/     final portals = await loadPortals();
/*217*/     final collected = <NewsArticle>[];
/*218*/     for (final portalUrl in portals) {
/*219*/       if (isBlockedHost(portalUrl)) continue;
/*220*/       try {
/*221*/         var body = await _fetchTextWithCorsFallback(portalUrl);
/*222*/         if (body == null) continue;
/*223*/         if (!body.contains('<item') && !body.contains('<entry')) {
/*224*/           final rssMatch = RegExp(r'''<link[^>]+type=["']application/(?:rss|atom)\+xml["'][^>]+href=["']([^"']+)["']''', caseSensitive: false).firstMatch(body);
/*225*/           if (rssMatch != null) {
/*226*/             final rssUrl = Uri.parse(portalUrl).resolve(rssMatch.group(1)!).toString();
/*227*/             body = await _fetchTextWithCorsFallback(rssUrl) ?? body;
/*228*/           }
/*229*/         }
/*230*/         final sourceName = Uri.parse(portalUrl).host.replaceFirst('www.', '');
/*231*/         final items = RegExp(r'<(?:item|entry)\b[^>]*>([\s\S]*?)</(?:item|entry)>', caseSensitive: false).allMatches(body);
/*232*/         var count = 0;
/*233*/         for (final m in items) {
/*234*/           if (count >= 10) break;
/*235*/           final block = m.group(1) ?? '';
/*236*/           final title = _stripHtml(_extractTag(block, 'title'));
/*237*/           final link = _extractLink(block);
/*238*/           final desc = _stripHtml(_extractTag(block, 'content:encoded').isNotEmpty ? _extractTag(block, 'content:encoded') : _extractTag(block, 'description'));
/*239*/           final pubRaw = _extractTag(block, 'pubDate').isNotEmpty ? _extractTag(block, 'pubDate') : _extractTag(block, 'updated');
/*240*/           if (title.isEmpty || link.isEmpty || isBlockedHost(link)) continue;
/*241*/           final pubIso = _parseToIso(pubRaw);
/*242*/           final isBn = RegExp(r'[\u0980-\u09FF]').hasMatch('$title $desc');
/*243*/           final cleanBody = desc.length >= 40 ? desc : title;
/*244*/           final article = NewsArticle(
/*245*/             id: 'custom_${link.hashCode.abs()}',
/*246*/             headline: title,
/*247*/             source: sourceName,
/*248*/             lang: isBn ? 'bn' : 'en',
/*249*/             publishedAt: pubIso,
/*250*/             gist: cleanBody.length > 220 ? '${cleanBody.substring(0, 217)}...' : cleanBody,
/*251*/             fullText: cleanBody,
/*252*/             canonicalUrl: link,
/*253*/           );
/*254*/           if (article.isWithin36Hours()) {
/*255*/             collected.add(article);
/*256*/             count++;
/*257*/           }
/*258*/         }
/*259*/       } catch (_) {}
/*260*/     }
/*261*/     return collected;
/*262*/   }
/*263*/   static String _extractTag(String xml, String tag) {
/*264*/     final m = RegExp('<$tag\\b[^>]*>([\\s\\S]*?)</$tag>', caseSensitive: false).firstMatch(xml);
/*265*/     return (m?.group(1) ?? '').replaceAll(RegExp(r'<!\[CDATA\[|\]\]>'), '').trim();
/*266*/   }
/*267*/   static String _extractLink(String xml) {
/*268*/     final direct = _extractTag(xml, 'link');
/*269*/     if (direct.startsWith('http')) return direct;
/*270*/     final attr = RegExp(r'''<link[^>]+href=["']([^"']+)["']''', caseSensitive: false).firstMatch(xml);
/*271*/     return (attr?.group(1) ?? '').trim();
/*272*/   }
/*273*/   static String _stripHtml(String input) {
/*274*/     return input
/*275*/         .replaceAll(RegExp(r'<[^>]*>'), ' ')
/*276*/         .replaceAll('&amp;', '&')
/*277*/         .replaceAll('&quot;', '"')
/*278*/         .replaceAll('&#39;', "'")
/*279*/         .replaceAll('&nbsp;', ' ')
/*280*/         .replaceAll(RegExp(r'\s+'), ' ')
/*281*/         .trim();
/*282*/   }
/*283*/   static String _parseToIso(String raw) {
/*284*/     if (raw.isEmpty) return DateTime.now().toUtc().toIso8601String();
/*285*/     final iso = DateTime.tryParse(raw);
/*286*/     if (iso != null) return iso.toUtc().toIso8601String();
/*287*/     final m = RegExp(r'(\d{1,2})\s+([A-Za-z]{3})\s+(\d{4})\s+(\d{2}):(\d{2}):(\d{2})').firstMatch(raw);
/*288*/     if (m != null) {
/*289*/       const months = {'jan': 1, 'feb': 2, 'mar': 3, 'apr': 4, 'may': 5, 'jun': 6, 'jul': 7, 'aug': 8, 'sep': 9, 'oct': 10, 'nov': 11, 'dec': 12};
/*290*/       final mon = months[m.group(2)!.toLowerCase()] ?? 1;
/*291*/       return DateTime.utc(int.parse(m.group(3)!), mon, int.parse(m.group(1)!), int.parse(m.group(4)!), int.parse(m.group(5)!), int.parse(m.group(6)!)).toIso8601String();
/*292*/     }
/*293*/     return DateTime.now().toUtc().toIso8601String();
/*294*/   }
/*295*/ }

/*297*/ // === [08] ROOT APPLICATION WIDGET & ANDROID TV SHORTCUTS ===
/*298*/ class KiKhoborApp extends StatelessWidget {
/*299*/   const KiKhoborApp({super.key});
/*300*/   @override
/*301*/   Widget build(BuildContext context) {
/*302*/     final baseTheme = ThemeData.dark(useMaterial3: true);
/*303*/     return Shortcuts(
/*304*/       shortcuts: <LogicalKeySet, Intent>{
/*305*/         LogicalKeySet(LogicalKeyboardKey.select): const ActivateIntent(),
/*306*/         LogicalKeySet(LogicalKeyboardKey.enter): const ActivateIntent(),
/*307*/       },
/*308*/       child: MaterialApp(
/*309*/         title: 'Ki Khobor?',
/*310*/         debugShowCheckedModeBanner: false,
/*311*/         theme: baseTheme.copyWith(
/*312*/           scaffoldBackgroundColor: KiColors.bgDeepTeal,
/*313*/           colorScheme: const ColorScheme.dark(
/*314*/             primary: KiColors.goldBright,
/*315*/             onPrimary: KiColors.bgDeepTeal,
/*316*/             secondary: KiColors.goldAntique,
/*317*/             onSecondary: KiColors.bgDeepTeal,
/*318*/             surface: KiColors.surfaceTeal,
/*319*/             onSurface: KiColors.goldSoft,
/*320*/           ),
/*321*/           textTheme: GoogleFonts.notoSansBengaliTextTheme(baseTheme.textTheme).apply(
/*322*/             bodyColor: KiColors.goldSoft,
/*323*/             displayColor: KiColors.goldSoft,
/*324*/           ),
/*325*/           appBarTheme: const AppBarTheme(
/*326*/             backgroundColor: KiColors.appBarTeal,
/*327*/             foregroundColor: KiColors.goldBright,
/*328*/             elevation: 0,
/*329*/             surfaceTintColor: Colors.transparent,
/*330*/           ),
/*331*/           dialogTheme: DialogThemeData(
/*332*/             backgroundColor: KiColors.surfaceTeal,
/*333*/             shape: RoundedRectangleBorder(
/*334*/               borderRadius: BorderRadius.circular(14),
/*335*/               side: const BorderSide(color: KiColors.goldAntique, width: 1.5),
/*336*/             ),
/*337*/           ),
/*338*/         ),
/*339*/         home: const HomeFeedScreen(),
/*340*/       ),
/*341*/     );
/*342*/   }
/*343*/ }

/*345*/ // === [09] ANDROID TV D-PAD FOCUS CARD: Golden Highlight & Smooth Auto-Scroll ===
/*346*/ class TvFocusableCard extends StatefulWidget {
/*347*/   final Widget child;
/*348*/   final VoidCallback onTap;
/*349*/   final BorderRadius borderRadius;
/*350*/   const TvFocusableCard({
/*351*/     super.key,
/*352*/     required this.child,
/*353*/     required this.onTap,
/*354*/     this.borderRadius = const BorderRadius.all(Radius.circular(12)),
/*355*/   });
/*356*/   @override
/*357*/   State<TvFocusableCard> createState() => _TvFocusableCardState();
/*358*/ }
/*359*/ class _TvFocusableCardState extends State<TvFocusableCard> {
/*360*/   bool _focused = false;
/*361*/   @override
/*362*/   Widget build(BuildContext context) {
/*363*/     return Focus(
/*364*/       onFocusChange: (hasFocus) {
/*365*/         setState(() => _focused = hasFocus);
/*366*/         if (hasFocus) {
/*367*/           Scrollable.ensureVisible(context, duration: const Duration(milliseconds: 220), alignment: 0.35, curve: Curves.easeOut);
/*368*/         }
/*369*/       },
/*370*/       onKeyEvent: (_, event) {
/*371*/         if (event is KeyDownEvent && (event.logicalKey == LogicalKeyboardKey.select || event.logicalKey == LogicalKeyboardKey.enter)) {
/*372*/           widget.onTap();
/*373*/           return KeyEventResult.handled;
/*374*/         }
/*375*/         return KeyEventResult.ignored;
/*376*/       },
/*377*/       child: InkWell(
/*378*/         onTap: widget.onTap,
/*379*/         borderRadius: widget.borderRadius,
/*380*/         child: AnimatedContainer(
/*381*/           duration: const Duration(milliseconds: 140),
/*382*/           decoration: BoxDecoration(
/*383*/             color: _focused ? KiColors.surfaceFocusTeal : KiColors.surfaceTeal,
/*384*/             borderRadius: widget.borderRadius,
/*385*/             border: Border.all(color: _focused ? KiColors.goldBright : KiColors.borderTeal, width: _focused ? 3.0 : 1.2),
/*386*/             boxShadow: _focused ? [BoxShadow(color: KiColors.goldBright.withValues(alpha: 0.28), blurRadius: 14, spreadRadius: 1)] : null,
/*387*/           ),
/*388*/           child: widget.child,
/*389*/         ),
/*390*/       ),
/*391*/     );
/*392*/   }
/*393*/ }

/*395*/ // === [10] HOME SCREEN: 36-Hour Feed, Sticky Update Banner, Language Filter & Custom Portals ===
/*396*/ class HomeFeedScreen extends StatefulWidget {
/*397*/   const HomeFeedScreen({super.key});
/*398*/   @override
/*399*/   State<HomeFeedScreen> createState() => _HomeFeedScreenState();
/*400*/ }
/*401*/ class _HomeFeedScreenState extends State<HomeFeedScreen> {
/*402*/   final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();
/*403*/   List<NewsArticle> _articles = [];
/*404*/   bool _loading = true;
/*405*/   String? _error;
/*406*/   Timer? _autoTimer;
/*407*/   String _selectedLanguage = 'all';
/*408*/   bool _showUpdateBanner = false;
/*409*/   String _latestApkUrl = kApkDownloadUrl;
/*410*/   String get _selectedLanguageLabel => _selectedLanguage == 'bn' ? 'Bengali' : (_selectedLanguage == 'en' ? 'English' : 'All');
/*411*/   List<NewsArticle> get _filteredArticles => _selectedLanguage == 'all' ? _articles : _articles.where((a) => a.lang == _selectedLanguage).toList();
/*412*/   @override
/*413*/   void initState() {
/*414*/     super.initState();
/*415*/     _initAndFetch();
/*416*/     _checkForAppUpdate();
/*417*/     _autoTimer = Timer.periodic(const Duration(minutes: 15), (_) => _fetchFeed(silent: true));
/*418*/   }
/*419*/   @override
/*420*/   void dispose() {
/*421*/     _autoTimer?.cancel();
/*422*/     super.dispose();
/*423*/   }
/*424*/   Future<void> _initAndFetch() async {
/*425*/     await BookmarkStore.loadAndPurgeExpired();
/*426*/     await _fetchFeed();
/*427*/   }
/*428*/   Future<void> _checkForAppUpdate() async {
/*429*/     if (kIsWeb) return;
/*430*/     try {
/*431*/       final res = await http.get(Uri.parse('$kVersionCheckUrl?t=${DateTime.now().millisecondsSinceEpoch}')).timeout(const Duration(seconds: 6));
/*432*/       if (res.statusCode != 200) return;
/*433*/       final data = jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>;
/*434*/       final remoteBuild = int.tryParse((data['version_code'] ?? '0').toString()) ?? 0;
/*435*/       final remoteApk = (data['apk_url'] ?? kApkDownloadUrl).toString();
/*436*/       if (remoteBuild > kAppBuildNumber && mounted) {
/*437*/         setState(() {
/*438*/           _showUpdateBanner = true;
/*439*/           _latestApkUrl = remoteApk;
/*440*/         });
/*441*/       }
/*442*/     } catch (_) {}
/*443*/   }
/*444*/   Future<void> _startBackgroundUpdate() async {
/*445*/     setState(() => _showUpdateBanner = false);
/*446*/     final uri = Uri.parse(_latestApkUrl);
/*447*/     final launched = await launchUrl(uri, mode: LaunchMode.externalApplication);
/*448*/     if (mounted) {
/*449*/       ScaffoldMessenger.of(context).showSnackBar(
/*450*/         SnackBar(
/*451*/           content: Text(launched ? 'Downloading update in background — tap the file when finished to update without uninstalling.' : 'Could not open download link.'),
/*452*/           backgroundColor: KiColors.surfaceFocusTeal,
/*453*/           duration: const Duration(seconds: 4),
/*454*/         ),
/*455*/       );
/*456*/     }
/*457*/   }
/*458*/   Future<void> _fetchFeed({bool silent = false}) async {
/*459*/     if (!silent) {
/*460*/       setState(() {
/*461*/         _loading = true;
/*462*/         _error = null;
/*463*/       });
/*464*/     }
/*465*/     try {
/*466*/       final res = await http.get(Uri.parse('$kFeedUrl?t=${DateTime.now().millisecondsSinceEpoch}')).timeout(const Duration(seconds: 8));
/*467*/       if (res.statusCode != 200) throw Exception('HTTP ${res.statusCode}');
/*468*/       final data = jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>;
/*469*/       final list = (data['articles'] as List? ?? [])
/*470*/           .map((e) => NewsArticle.fromJson(e as Map<String, dynamic>))
/*471*/           .where((a) => a.headline.isNotEmpty && a.fullText.isNotEmpty && a.isWithin36Hours())
/*472*/           .toList();
/*473*/       final customList = await CustomPortalStore.fetchArticlesFromCustomPortals();
/*474*/       final seenUrls = list.map((a) => a.canonicalUrl).toSet();
/*475*/       for (final c in customList) {
/*476*/         if (!seenUrls.contains(c.canonicalUrl)) {
/*477*/           list.add(c);
/*478*/           seenUrls.add(c.canonicalUrl);
/*479*/         }
/*480*/       }
/*481*/       list.sort((a, b) => b.publishedAt.compareTo(a.publishedAt));
/*482*/       if (mounted) {
/*483*/         setState(() {
/*484*/           _articles = list;
/*485*/           _loading = false;
/*486*/         });
/*487*/       }
/*488*/     } catch (_) {
/*489*/       if (mounted && !silent) {
/*490*/         setState(() {
/*491*/           _loading = false;
/*492*/           _error = 'Unable to retrieve live feed. Check internet or open Bookmark for offline reading.';
/*493*/         });
/*494*/       }
/*495*/     }
/*496*/   }
Future<void> _openArticle(NewsArticle article) async {
    await BookmarkStore.autoSaveOnOpen(article);
    if (!mounted) return;
    final visible = _filteredArticles;
    final idx = visible.indexWhere((a) => a.id == article.id);
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ArticleReaderScreen(
          article: article,
          openedFromBookmarks: false,
          homeArticles: visible,
          currentIndex: idx,
        ),
      ),
    );
  }

/*507*/   // === [11] HAMBURGER MENU DIALOG: Filter News Language (All / Bengali / English) ===
/*508*/   void _showLanguageFilterDialog() {
/*509*/     Navigator.of(context).pop();
/*510*/     final options = <Map<String, String>>[
/*511*/       {'code': 'all', 'label': 'All', 'desc': 'Show both Bengali and English news'},
/*512*/       {'code': 'bn', 'label': 'Bengali', 'desc': 'Show Bengali news articles only'},
/*513*/       {'code': 'en', 'label': 'English', 'desc': 'Show English news articles only'},
/*514*/     ];
/*515*/     showDialog<void>(
/*516*/       context: context,
/*517*/       builder: (ctx) => AlertDialog(
/*518*/         title: const Text('Filter News Language', style: TextStyle(color: KiColors.goldBright, fontWeight: FontWeight.bold)),
/*519*/         content: SizedBox(
/*520*/           width: 380,
/*521*/           child: Column(
/*522*/             mainAxisSize: MainAxisSize.min,
/*523*/             children: options.map((opt) {
/*524*/               final isSelected = _selectedLanguage == opt['code'];
/*525*/               return ListTile(
/*526*/                 shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
/*527*/                 tileColor: isSelected ? KiColors.surfaceFocusTeal : Colors.transparent,
/*528*/                 leading: Icon(isSelected ? Icons.radio_button_checked_rounded : Icons.radio_button_off_rounded, color: KiColors.goldBright),
/*529*/                 title: Text(opt['label']!, style: TextStyle(color: isSelected ? KiColors.goldBright : KiColors.goldSoft, fontSize: 17, fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500)),
/*530*/                 subtitle: Text(opt['desc']!, style: const TextStyle(color: KiColors.tealTextSoft, fontSize: 12.5)),
/*531*/                 onTap: () {
/*532*/                   setState(() => _selectedLanguage = opt['code']!);
/*533*/                   Navigator.of(ctx).pop();
/*534*/                 },
/*535*/               );
/*536*/             }).toList(),
/*537*/           ),
/*538*/         ),
/*539*/         actions: [
/*540*/           TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('Cancel', style: TextStyle(color: KiColors.tealTextSoft))),
/*541*/         ],
/*542*/       ),
/*543*/     );
/*544*/   }

/*546*/   // === [12] HAMBURGER MENU DIALOG: Add News Portal (Rectangular Input Box + Enter) ===
/*547*/   void _showAddPortalDialog() {
/*548*/     Navigator.of(context).pop();
/*549*/     final controller = TextEditingController();
String? errorMsg;
    var isScanning = false;
    Future<void> submitPortal(BuildContext ctx, StateSetter setDlgState) async {
      if (isScanning) return;
      setDlgState(() {
        isScanning = true;
        errorMsg = null;
      });
      final err = await CustomPortalStore.addPortalUrl(controller.text);
      if (err != null) {
        if (ctx.mounted) {
          setDlgState(() {
            isScanning = false;
            errorMsg = err;
          });
        }
        return;
      }
      if (!ctx.mounted) return;
/*558*/       Navigator.of(ctx).pop();
/*559*/       if (mounted) {
/*560*/         ScaffoldMessenger.of(context).showSnackBar(
/*561*/           const SnackBar(content: Text('News portal added! Refreshing news feed...'), backgroundColor: KiColors.surfaceFocusTeal),
/*562*/         );
/*563*/       }
/*564*/       await _fetchFeed();
/*565*/     }
/*566*/     showDialog<void>(
/*567*/       context: context,
/*568*/       builder: (ctx) => StatefulBuilder(
/*569*/         builder: (ctx, setDlgState) => AlertDialog(
/*570*/           title: const Text('Add New News Portal', style: TextStyle(color: KiColors.goldBright, fontWeight: FontWeight.bold)),
/*571*/           content: SizedBox(
/*572*/             width: 420,
/*573*/             child: Column(
/*574*/               mainAxisSize: MainAxisSize.min,
/*575*/               crossAxisAlignment: CrossAxisAlignment.start,
/*576*/               children: [
/*577*/                 const Text(
/*578*/                   'Enter the link of the news portal/feed from which you would like to view the news',
/*579*/                   style: TextStyle(color: KiColors.goldSoft, fontSize: 15.5, height: 1.45),
/*580*/                 ),
/*581*/                 const SizedBox(height: 14),
/*582*/                 TextField(
/*583*/                   controller: controller,
/*584*/                   autofocus: true,
/*585*/                   style: const TextStyle(color: KiColors.goldSoft, fontSize: 15),
/*586*/                   cursorColor: KiColors.goldBright,
/*587*/                   textInputAction: TextInputAction.done,
/*588*/                   onSubmitted: (_) => submitPortal(ctx, setDlgState),
/*589*/                   decoration: InputDecoration(
/*590*/                     filled: true,
/*591*/                     fillColor: KiColors.bgDeepTeal,
/*592*/                     hintText: 'https://...',
/*593*/                     hintStyle: TextStyle(color: KiColors.tealTextSoft.withValues(alpha: 0.6)),
/*594*/                     errorText: errorMsg,
/*595*/                     errorStyle: const TextStyle(color: KiColors.goldBright),
/*596*/                     enabledBorder: const OutlineInputBorder(borderRadius: BorderRadius.zero, borderSide: BorderSide(color: KiColors.goldAntique, width: 1.5)),
/*597*/                     focusedBorder: const OutlineInputBorder(borderRadius: BorderRadius.zero, borderSide: BorderSide(color: KiColors.goldBright, width: 2.2)),
/*598*/                   ),
/*599*/                 ),
/*600*/               ],
/*601*/             ),
/*602*/           ),
/*603*/           actions: [
/*604*/             TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('Cancel', style: TextStyle(color: KiColors.tealTextSoft))),
ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: KiColors.goldBright, foregroundColor: KiColors.bgDeepTeal),
              onPressed: isScanning ? null : () => submitPortal(ctx, setDlgState),
              child: isScanning
                  ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2.2, color: KiColors.bgDeepTeal))
                  : const Text('Enter', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15.5)),
            ),
/*610*/           ],
/*611*/         ),
/*612*/       ),
/*613*/     );
/*614*/   }

/*616*/   // === [13] HAMBURGER MENU DIALOG: Web App Link (Browser Copy Link + APK Download) ===
/*617*/   void _showWebAppAndDownloadDialog() {
/*618*/     Navigator.of(context).pop();
/*619*/     showDialog<void>(
/*620*/       context: context,
/*621*/       builder: (ctx) => AlertDialog(
/*622*/         title: const Text('Web App Link', style: TextStyle(color: KiColors.goldBright, fontWeight: FontWeight.bold)),
/*623*/         content: SizedBox(
/*624*/           width: 420,
/*625*/           child: Column(
/*626*/             mainAxisSize: MainAxisSize.min,
/*627*/             crossAxisAlignment: CrossAxisAlignment.stretch,
/*628*/             children: [
/*629*/               const Text('Open this app in any browser', style: TextStyle(color: KiColors.goldSoft, fontSize: 16.5, fontWeight: FontWeight.w600)),
/*630*/               const SizedBox(height: 6),
/*631*/               const SelectableText(kWebAppUrl, style: TextStyle(color: KiColors.tealTextSoft, fontSize: 13.5)),
/*632*/               const SizedBox(height: 10),
/*633*/               OutlinedButton.icon(
/*634*/                 style: OutlinedButton.styleFrom(foregroundColor: KiColors.goldBright, side: const BorderSide(color: KiColors.goldBright, width: 1.4)),
/*635*/                 onPressed: () {
/*636*/                   Clipboard.setData(const ClipboardData(text: kWebAppUrl));
/*637*/                   Navigator.of(ctx).pop();
/*638*/                   ScaffoldMessenger.of(context).showSnackBar(
/*639*/                     const SnackBar(content: Text('Web App link copied!'), backgroundColor: KiColors.surfaceFocusTeal),
/*640*/                   );
/*641*/                 },
/*642*/                 icon: const Icon(Icons.copy_rounded, size: 18),
/*643*/                 label: const Text('Copy Link', style: TextStyle(fontWeight: FontWeight.bold)),
/*644*/               ),
/*645*/               const Padding(padding: EdgeInsets.symmetric(vertical: 14), child: Divider(color: KiColors.borderTeal)),
/*646*/               const Text('Want to download the app?', style: TextStyle(color: KiColors.goldSoft, fontSize: 16.5, fontWeight: FontWeight.w600)),
/*647*/               const SizedBox(height: 10),
/*648*/               ElevatedButton.icon(
/*649*/                 style: ElevatedButton.styleFrom(backgroundColor: KiColors.goldBright, foregroundColor: KiColors.bgDeepTeal),
/*650*/                 onPressed: () async {
/*651*/                   final uri = Uri.parse(kApkDownloadUrl);
/*652*/                   final launched = await launchUrl(uri, mode: LaunchMode.externalApplication);
/*653*/                   if (!launched) {
/*654*/                     await Clipboard.setData(const ClipboardData(text: kApkDownloadUrl));
/*655*/                     if (mounted) {
/*656*/                       ScaffoldMessenger.of(context).showSnackBar(
/*657*/                         const SnackBar(content: Text('APK download link copied to clipboard!'), backgroundColor: KiColors.surfaceFocusTeal),
/*658*/                       );
/*659*/                     }
/*660*/                   }
/*661*/                   if (ctx.mounted) Navigator.of(ctx).pop();
/*662*/                 },
/*663*/                 icon: const Icon(Icons.download_rounded, size: 20),
/*664*/                 label: const Text('Click here', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15.5)),
/*665*/               ),
/*666*/             ],
/*667*/           ),
/*668*/         ),
/*669*/         actions: [
/*670*/           TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('Close', style: TextStyle(color: KiColors.tealTextSoft))),
/*671*/         ],
/*672*/       ),
/*673*/     );
/*674*/   }

/*676*/   // === [14] HOME SCREEN BUILD: Top Bar, Hamburger Drawer, Feed Body & Floating Sticky Update Tab ===
/*677*/   @override
/*678*/   Widget build(BuildContext context) {
/*679*/     final isTvOrWide = MediaQuery.of(context).size.width >= 840;
/*680*/     return Scaffold(
/*681*/       key: _scaffoldKey,
/*682*/       appBar: AppBar(
/*683*/         title: Row(
/*684*/           children: [
/*685*/             ClipRRect(borderRadius: BorderRadius.circular(8), child: Image.asset('assets/app_icon.png', width: 32, height: 32, fit: BoxFit.cover)),
/*686*/             const SizedBox(width: 10),
/*687*/             Text('Ki Khobor?', style: TextStyle(color: KiColors.goldBright, fontWeight: FontWeight.w700, fontSize: isTvOrWide ? 26 : 21, letterSpacing: 0.2)),
/*688*/             if (_selectedLanguage != 'all') ...[
/*689*/               const SizedBox(width: 10),
/*690*/               Container(
/*691*/                 padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
/*692*/                 decoration: BoxDecoration(color: KiColors.surfaceFocusTeal, borderRadius: BorderRadius.circular(6), border: Border.all(color: KiColors.goldAntique)),
/*693*/                 child: Text(_selectedLanguageLabel, style: const TextStyle(color: KiColors.goldBright, fontSize: 12, fontWeight: FontWeight.w600)),
/*694*/               ),
/*695*/             ],
/*696*/           ],
/*697*/         ),
/*698*/         bottom: PreferredSize(preferredSize: const Size.fromHeight(1.5), child: Container(height: 1.5, color: KiColors.goldAntique.withValues(alpha: 0.6))),
/*699*/         actions: [
/*700*/           IconButton(tooltip: 'Refresh News', icon: const Icon(Icons.refresh_rounded, color: KiColors.goldBright, size: 26), onPressed: _fetchFeed),
/*701*/           IconButton(tooltip: 'Menu', icon: const Icon(Icons.menu_rounded, color: KiColors.goldBright, size: 28), onPressed: () => _scaffoldKey.currentState?.openEndDrawer()),
/*702*/           const SizedBox(width: 6),
/*703*/         ],
/*704*/       ),
/*705*/       endDrawer: Drawer(
/*706*/         backgroundColor: KiColors.appBarTeal,
/*707*/         child: SafeArea(
/*708*/           child: Column(
/*709*/             crossAxisAlignment: CrossAxisAlignment.stretch,
/*710*/             children: [
/*711*/               Container(
/*712*/                 padding: const EdgeInsets.fromLTRB(20, 22, 20, 18),
/*713*/                 decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: KiColors.goldAntique, width: 1.2))),
/*714*/                 child: Row(
/*715*/                   children: [
/*716*/                     ClipRRect(borderRadius: BorderRadius.circular(10), child: Image.asset('assets/app_icon.png', width: 44, height: 44, fit: BoxFit.cover)),
/*717*/                     const SizedBox(width: 12),
/*718*/                     const Column(
/*719*/                       crossAxisAlignment: CrossAxisAlignment.start,
/*720*/                       children: [
/*721*/                         Text('Ki Khobor?', style: TextStyle(color: KiColors.goldBright, fontSize: 22, fontWeight: FontWeight.bold)),
/*722*/                         Text('Fresh News From Last 24 Hours', style: TextStyle(color: KiColors.tealTextSoft, fontSize: 12.5)),
/*723*/                       ],
/*724*/                     ),
/*725*/                   ],
/*726*/                 ),
/*727*/               ),
/*728*/               const SizedBox(height: 10),
/*729*/               ListTile(
/*730*/                 leading: const Icon(Icons.bookmarks_rounded, color: KiColors.goldBright),
/*731*/                 title: const Text('Bookmark', style: TextStyle(color: KiColors.goldSoft, fontSize: 18, fontWeight: FontWeight.w600)),
/*732*/                 subtitle: const Text('Offline articles with 24h auto-clear & heart pinning to keep permanently!', style: TextStyle(color: KiColors.tealTextSoft, fontSize: 13)),
/*733*/                 onTap: () {
/*734*/                   Navigator.of(context).pop();
/*735*/                   Navigator.of(context).push(MaterialPageRoute(builder: (_) => const BookmarksScreen()));
/*736*/                 },
/*737*/               ),
/*738*/               const Divider(color: KiColors.borderTeal, indent: 16, endIndent: 16),
/*739*/               ListTile(
/*740*/                 leading: const Icon(Icons.translate_rounded, color: KiColors.goldBright),
/*741*/                 title: const Text('Filter News Language', style: TextStyle(color: KiColors.goldSoft, fontSize: 17, fontWeight: FontWeight.w600)),
/*742*/                 subtitle: Text('Showing: $_selectedLanguageLabel', style: const TextStyle(color: KiColors.tealTextSoft, fontSize: 13)),
/*743*/                 onTap: _showLanguageFilterDialog,
/*744*/               ),
/*745*/               const Divider(color: KiColors.borderTeal, indent: 16, endIndent: 16),
/*746*/               ListTile(
/*747*/                 leading: const Icon(Icons.add_circle_outline_rounded, color: KiColors.goldAntique),
/*748*/                 title: const Text('Add New News Portal', style: TextStyle(color: KiColors.goldSoft, fontSize: 17, fontWeight: FontWeight.w600)),
/*749*/                 subtitle: const Text('Enter any official news portal or RSS feed link', style: TextStyle(color: KiColors.tealTextSoft, fontSize: 13)),
/*750*/                 onTap: _showAddPortalDialog,
/*751*/               ),
/*752*/               const Divider(color: KiColors.borderTeal, indent: 16, endIndent: 16),
/*753*/               ListTile(
/*754*/                 leading: const Icon(Icons.laptop_mac_rounded, color: KiColors.goldAntique),
/*755*/                 title: const Text('Web App Link', style: TextStyle(color: KiColors.goldSoft, fontSize: 17, fontWeight: FontWeight.w600)),
/*756*/                 subtitle: const Text('Open in browser or download the .apk', style: TextStyle(color: KiColors.tealTextSoft, fontSize: 13)),
/*757*/                 onTap: _showWebAppAndDownloadDialog,
/*758*/               ),
/*759*/             ],
/*760*/           ),
/*761*/         ),
/*762*/       ),
/*763*/       body: _buildBody(isTvOrWide),
/*764*/       bottomNavigationBar: _showUpdateBanner
/*765*/           ? SafeArea(
/*766*/               child: Container(
/*767*/                 margin: const EdgeInsets.fromLTRB(12, 0, 12, 10),
/*768*/                 padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
/*769*/                 decoration: BoxDecoration(
/*770*/                   color: KiColors.appBarTeal,
/*771*/                   borderRadius: BorderRadius.circular(14),
/*772*/                   border: Border.all(color: KiColors.goldBright, width: 1.8),
/*773*/                   boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.45), blurRadius: 12, offset: const Offset(0, 4))],
/*774*/                 ),
/*775*/                 child: Column(
/*776*/                   mainAxisSize: MainAxisSize.min,
/*777*/                   crossAxisAlignment: CrossAxisAlignment.start,
/*778*/                   children: [
/*779*/                     const Text('UPDATE AVAILABLE!', style: TextStyle(color: KiColors.goldBright, fontSize: 15.5, fontWeight: FontWeight.w800, letterSpacing: 0.5)),
/*780*/                     const SizedBox(height: 4),
/*781*/                     const Text('A new version of this app is now ready, while you use this version. Would you like to update?', style: TextStyle(color: KiColors.goldSoft, fontSize: 14, height: 1.35)),
/*782*/                     const SizedBox(height: 10),
/*783*/                     Row(
/*784*/                       mainAxisAlignment: MainAxisAlignment.end,
/*785*/                       children: [
/*786*/                         OutlinedButton(
/*787*/                           style: OutlinedButton.styleFrom(foregroundColor: KiColors.tealTextSoft, side: const BorderSide(color: KiColors.goldAntique)),
/*788*/                           onPressed: () => setState(() => _showUpdateBanner = false),
/*789*/                           child: const Text('No', style: TextStyle(fontWeight: FontWeight.w600)),
/*790*/                         ),
/*791*/                         const SizedBox(width: 10),
/*792*/                         ElevatedButton(
/*793*/                           style: ElevatedButton.styleFrom(backgroundColor: KiColors.goldBright, foregroundColor: KiColors.bgDeepTeal),
/*794*/                           onPressed: _startBackgroundUpdate,
/*795*/                           child: const Text('Yes', style: TextStyle(fontWeight: FontWeight.bold)),
/*796*/                         ),
/*797*/                       ],
/*798*/                     ),
/*799*/                   ],
/*800*/                 ),
/*801*/               ),
/*802*/             )
/*803*/           : null,
/*804*/     );
/*805*/   }
/*806*/   Widget _buildBody(bool isTvOrWide) {
/*807*/     if (_loading) {
/*808*/       return const Center(child: CircularProgressIndicator(color: KiColors.goldBright));
/*809*/     }
/*810*/     if (_error != null && _articles.isEmpty) {
/*811*/       return Center(
/*812*/         child: Padding(
/*813*/           padding: const EdgeInsets.all(28),
/*814*/           child: Column(
/*815*/             mainAxisSize: MainAxisSize.min,
/*816*/             children: [
/*817*/               const Icon(Icons.wifi_off_rounded, color: KiColors.goldAntique, size: 48),
/*818*/               const SizedBox(height: 14),
/*819*/               Text(_error!, textAlign: TextAlign.center, style: const TextStyle(color: KiColors.goldSoft, fontSize: 17)),
/*820*/               const SizedBox(height: 18),
/*821*/               ElevatedButton.icon(
/*822*/                 style: ElevatedButton.styleFrom(backgroundColor: KiColors.goldBright, foregroundColor: KiColors.bgDeepTeal),
/*823*/                 onPressed: _fetchFeed,
/*824*/                 icon: const Icon(Icons.refresh),
/*825*/                 label: const Text('Try Again', style: TextStyle(fontWeight: FontWeight.bold)),
/*826*/               ),
/*827*/             ],
/*828*/           ),
/*829*/         ),
/*830*/       );
/*831*/     }
/*832*/     final visibleArticles = _filteredArticles;
/*833*/     if (visibleArticles.isEmpty) {
/*834*/       return Center(
/*835*/         child: Padding(
/*836*/           padding: const EdgeInsets.all(24),
/*837*/           child: Text(
/*838*/             _selectedLanguage == 'all'
/*839*/                 ? 'No news articles published in the last 24 hours.\nTap Refresh icon at the top to check again.'
/*840*/                 : 'No $_selectedLanguageLabel news articles published in the last 24 hours.\nSwitch Filter News Language to All in the menu or tap Refresh.',
/*841*/             textAlign: TextAlign.center,
/*842*/             style: const TextStyle(color: KiColors.tealTextSoft, fontSize: 16, height: 1.5),
/*843*/           ),
/*844*/         ),
/*845*/       );
/*846*/     }
/*847*/     return NewsSnippetCollection(articles: visibleArticles, isTvOrWide: isTvOrWide, onOpen: _openArticle);
/*848*/   }
/*849*/ }

/*851*/ // === [15] SHARED NEWS SNIPPET LIST / TV GRID (Used by Home Screen & Bookmarks) ===
class NewsSnippetCollection extends StatelessWidget {
  final List<NewsArticle> articles;
  final bool isTvOrWide;
  final ValueChanged<NewsArticle> onOpen;
  final Set<String> pinnedIds;
  final ValueChanged<NewsArticle>? onTogglePin;
  final ValueChanged<NewsArticle>? onRemoveBookmark;
  const NewsSnippetCollection({
    super.key,
    required this.articles,
    required this.isTvOrWide,
    required this.onOpen,
    this.pinnedIds = const {},
    this.onTogglePin,
    this.onRemoveBookmark,
  });
  @override
  Widget build(BuildContext context) {
    if (isTvOrWide) {
      return GridView.builder(
        padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 22),
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: 2,
          crossAxisSpacing: 20,
          mainAxisSpacing: 18,
          childAspectRatio: onRemoveBookmark != null ? 1.55 : 2.05,
        ),
        itemCount: articles.length,
        itemBuilder: (_, i) => _buildSnippetCard(articles[i], true),
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
      itemCount: articles.length,
      separatorBuilder: (_, __) => const SizedBox(height: 12),
      itemBuilder: (_, i) => _buildSnippetCard(articles[i], false),
    );
  }
  Widget _buildSnippetCard(NewsArticle article, bool isTv) {
    final isPinned = pinnedIds.contains(article.id);
    final card = TvFocusableCard(
      onTap: () => onOpen(article),
      child: Padding(
        padding: EdgeInsets.all(isTv ? 20 : 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(article.headline, maxLines: isTv ? 2 : 3, overflow: TextOverflow.ellipsis, style: TextStyle(color: KiColors.goldSoft, fontSize: isTv ? 21 : 18, fontWeight: FontWeight.w700, height: 1.32)),
            const SizedBox(height: 8),
            Row(
              children: [
                Flexible(
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                    decoration: BoxDecoration(color: KiColors.bgDeepTeal, borderRadius: BorderRadius.circular(6), border: Border.all(color: KiColors.goldAntique, width: 1)),
                    child: Text(article.source, overflow: TextOverflow.ellipsis, style: TextStyle(color: KiColors.goldBright, fontSize: isTv ? 13.5 : 12.5, fontWeight: FontWeight.w600)),
                  ),
                ),
                if (onTogglePin != null) ...[
                  const Spacer(),
                  IconButton(
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(),
                    tooltip: isPinned ? 'Pinned forever in Bookmark' : 'Pin forever in Bookmark',
                    icon: Icon(isPinned ? Icons.favorite_rounded : Icons.favorite_border_rounded, color: KiColors.goldBright, size: isTv ? 26 : 22),
                    onPressed: () => onTogglePin!(article),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 9),
            Text(article.gist, maxLines: isTv ? 3 : 4, overflow: TextOverflow.ellipsis, style: TextStyle(color: KiColors.tealTextSoft, fontSize: isTv ? 16 : 14.8, height: 1.5)),
          ],
        ),
      ),
    );
    if (onRemoveBookmark == null) return card;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        card,
        const SizedBox(height: 6),
        Align(
          alignment: Alignment.center,
          child: TextButton.icon(
            style: TextButton.styleFrom(
              foregroundColor: KiColors.goldBright,
              backgroundColor: KiColors.appBarTeal,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24), side: const BorderSide(color: KiColors.goldAntique, width: 1.2)),
            ),
            onPressed: () => onRemoveBookmark!(article),
            icon: const Icon(Icons.bookmark_remove_rounded, size: 19),
            label: Text('Remove from bookmark', style: TextStyle(fontSize: isTv ? 15.5 : 14, fontWeight: FontWeight.w700)),
          ),
        ),
      ],
    );
  }
}

/*915*/ // === [16] BOOKMARKS SCREEN: Offline Reading List (Same Format as Home Screen) ===
/*916*/ class BookmarksScreen extends StatefulWidget {
/*917*/   const BookmarksScreen({super.key});
/*918*/   @override
/*919*/   State<BookmarksScreen> createState() => _BookmarksScreenState();
/*920*/ }
/*921*/ class _BookmarksScreenState extends State<BookmarksScreen> {
/*922*/   List<BookmarkRecord> _bookmarks = [];
/*923*/   bool _loading = true;
/*924*/   @override
/*925*/   void initState() {
/*926*/     super.initState();
/*927*/     _reload();
/*928*/   }
/*929*/   Future<void> _reload() async {
/*930*/     final items = await BookmarkStore.loadAndPurgeExpired();
/*931*/     if (mounted) {
/*932*/       setState(() {
/*933*/         _bookmarks = items;
/*934*/         _loading = false;
/*935*/       });
/*936*/     }
/*937*/   }
Future<void> _openBookmarked(NewsArticle article) async {
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => ArticleReaderScreen(article: article, openedFromBookmarks: true)),
    );
    await _reload();
  }
  Future<void> _toggleHeart(NewsArticle article) async {
    final next = await BookmarkStore.togglePin(article.id);
    await _reload();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(next ? 'Saved forever in Bookmark (Heart pinned).' : 'Unpinned — will auto-clear 24 hours after opening.'),
          backgroundColor: KiColors.surfaceFocusTeal,
          duration: const Duration(seconds: 2),
        ),
      );
    }
  }
  Future<void> _confirmRemoveBookmark(NewsArticle article) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Remove Bookmark', style: TextStyle(color: KiColors.goldBright, fontWeight: FontWeight.bold)),
        content: const Text('Do you want to permanently remove this news article from Bookmark?', style: TextStyle(color: KiColors.goldSoft, fontSize: 16.5, height: 1.45)),
        actions: [
          OutlinedButton(
            style: OutlinedButton.styleFrom(foregroundColor: KiColors.tealTextSoft, side: const BorderSide(color: KiColors.goldAntique)),
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('No', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: KiColors.goldBright, foregroundColor: KiColors.bgDeepTeal),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Yes', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await BookmarkStore.removePermanently(article.id);
      await _reload();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Article permanently removed from Bookmark.'), backgroundColor: KiColors.surfaceFocusTeal),
        );
      }
    }
  }
  @override
  Widget build(BuildContext context) {
    final isTvOrWide = MediaQuery.of(context).size.width >= 840;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Bookmark', style: TextStyle(color: KiColors.goldBright, fontWeight: FontWeight.w700)),
        bottom: PreferredSize(preferredSize: const Size.fromHeight(1.5), child: Container(height: 1.5, color: KiColors.goldAntique.withValues(alpha: 0.6))),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator(color: KiColors.goldBright))
          : _bookmarks.isEmpty
              ? const Center(
                  child: Padding(
                    padding: EdgeInsets.all(24),
                    child: Text(
                      'No bookmarked articles right now.\nTap any news snippet on the home screen to save it here for 24 hours.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: KiColors.tealTextSoft, fontSize: 16, height: 1.5),
                    ),
                  ),
                )
              : NewsSnippetCollection(
                  articles: _bookmarks.map((b) => b.article).toList(),
                  isTvOrWide: isTvOrWide,
                  pinnedIds: _bookmarks.where((b) => b.isPinned).map((b) => b.article.id).toSet(),
                  onOpen: _openBookmarked,
                  onTogglePin: _toggleHeart,
                  onRemoveBookmark: _confirmRemoveBookmark,
                ),
    );
  }
}

/*976*/ // === [17] ARTICLE READER SCREEN: Top-Left Audio News, Top-Right Heart & Sticky Bottom Remove Tab ===
class ArticleReaderScreen extends StatefulWidget {
  final NewsArticle article;
  final bool openedFromBookmarks;
  final List<NewsArticle> homeArticles;
  final int currentIndex;
  final bool autoStartAudio;
  final Map<String, String>? autoVoice;
  const ArticleReaderScreen({
    super.key,
    required this.article,
    required this.openedFromBookmarks,
    this.homeArticles = const [],
    this.currentIndex = -1,
    this.autoStartAudio = false,
    this.autoVoice,
  });
  @override
  State<ArticleReaderScreen> createState() => _ArticleReaderScreenState();
}
class _ArticleReaderScreenState extends State<ArticleReaderScreen> {
  final FlutterTts _tts = FlutterTts();
  bool _isSpeaking = false;
  bool _stopRequested = false;
  List> _playableVoices = [];
  @override
  void initState() {
    super.initState();
    _initTts();
  }
  @override
  void dispose() {
    _stopRequested = true;
    _tts.stop();
    super.dispose();
  }

  // === [18] AUDIO NEWS (TTS): Natural Indian Voices (bn-IN / en-IN), Active Filter & Chunked Playback ===
  Future<void> _initTts() async {
    await _tts.awaitSpeakCompletion(true);
    await _tts.setVolume(1.0);
    await _tts.setSpeechRate(widget.article.lang == 'bn' ? 0.45 : 0.48);
    final voices = await _refreshPlayableVoices();
    if (widget.autoStartAudio && mounted && !_stopRequested) {
      final preferred = widget.autoVoice;
      final preferredLoc = (preferred?['locale'] ?? '').toLowerCase();
      final matchesLang = preferred != null &&
          ((widget.article.lang == 'bn' && preferredLoc.startsWith('bn')) ||
              (widget.article.lang != 'bn' && preferredLoc.startsWith('en')));
      final chosen = matchesLang ? preferred : (voices.isNotEmpty ? voices.first : <String, String>{'name': '', 'locale': widget.article.lang == 'bn' ? 'bn-IN' : 'en-IN'});
      await _speakArticleInChunks(chosen);
    }
  }
/*1016*/   int _voiceQualityScore(String name, String locale) {
/*1017*/     final lowName = name.toLowerCase();
/*1018*/     final lowLoc = locale.toLowerCase();
/*1019*/     var score = 0;
/*1020*/     if (lowLoc == 'bn-in' || lowLoc == 'bn_in' || lowLoc == 'en-in' || lowLoc == 'en_in') score += 50;
/*1021*/     if (lowName.contains('neural') || lowName.contains('wavenet') || lowName.contains('natural') || lowName.contains('sherpa') || lowName.contains('indic')) score += 40;
/*1022*/     if (lowName.contains('local')) score += 15;
/*1023*/     return score;
/*1024*/   }
/*1025*/   Future<List<Map<String, String>>> _refreshPlayableVoices() async {
/*1026*/     final targetLang = widget.article.lang == 'bn' ? 'bn' : 'en';
/*1027*/     final verified = <Map<String, String>>[];
/*1028*/     try {
/*1029*/       final rawVoices = await _tts.getVoices;
/*1030*/       if (rawVoices is List) {
/*1031*/         final checkedLocales = <String, bool>{};
/*1032*/         for (final item in rawVoices) {
/*1033*/           if (item is! Map) continue;
/*1034*/           final name = (item['name'] ?? '').toString().trim();
/*1035*/           final locale = (item['locale'] ?? '').toString().trim();
/*1036*/           final netReq = (item['network_required'] ?? '').toString().toLowerCase();
/*1037*/           if (name.isEmpty || locale.isEmpty || netReq == 'true' || netReq == '1') continue;
/*1038*/           final locLow = locale.toLowerCase();
/*1039*/           final isRelevant = (targetLang == 'bn')
/*1040*/               ? (locLow.startsWith('bn') || locLow.contains('bengali'))
/*1041*/               : (locLow.startsWith('en-in') || locLow.startsWith('en_in') || locLow.startsWith('en-gb') || locLow.startsWith('en'));
/*1042*/           if (!isRelevant) continue;
/*1043*/           if (!checkedLocales.containsKey(locale)) {
/*1044*/             final avail = await _tts.isLanguageAvailable(locale);
/*1045*/             checkedLocales[locale] = (avail == true || avail == 1);
/*1046*/           }
/*1047*/           if (checkedLocales[locale] != true) continue;
/*1048*/           verified.add({
/*1049*/             'name': name,
/*1050*/             'locale': locale,
/*1051*/             'label': _formatVoiceLabel(name, locale, verified.length + 1),
/*1052*/             'score': _voiceQualityScore(name, locale).toString(),
/*1053*/           });
/*1054*/         }
/*1055*/       }
/*1056*/     } catch (_) {}
/*1057*/     verified.sort((a, b) => (int.tryParse(b['score'] ?? '0') ?? 0).compareTo(int.tryParse(a['score'] ?? '0') ?? 0));
/*1058*/     if (verified.isEmpty) {
/*1059*/       final fallbackCodes = targetLang == 'bn' ? ['bn-IN', 'bn-BD', 'bn'] : ['en-IN', 'en-GB', 'en-US'];
/*1060*/       for (final code in fallbackCodes) {
/*1061*/         final avail = await _tts.isLanguageAvailable(code);
/*1062*/         if (avail == true || avail == 1) {
/*1063*/           verified.add({
/*1064*/             'name': '',
/*1065*/             'locale': code,
/*1066*/             'label': targetLang == 'bn' ? 'Active Bengali Voice ($code)' : 'Active Indian English Voice ($code)',
/*1067*/           });
/*1068*/           break;
/*1069*/         }
/*1070*/       }
/*1071*/     }
/*1072*/     if (mounted) setState(() => _playableVoices = verified);
/*1073*/     return verified;
/*1074*/   }
/*1075*/   String _formatVoiceLabel(String rawName, String locale, int index) {
/*1076*/     final low = rawName.toLowerCase();
/*1077*/     final gender = (low.contains('female') || low.contains('-f-') || low.contains('sfg') || low.contains('ind-f')) ? 'Female' : ((low.contains('male') || low.contains('-m-') || low.contains('ind-m')) ? 'Male' : 'Natural Voice $index');
/*1078*/     final langTag = locale.toLowerCase().startsWith('bn') ? 'Bengali (India)' : 'Indian English';
/*1079*/     return '$langTag — $gender ($rawName)';
/*1080*/   }
/*1081*/   Future<void> _openAudioNewsPicker() async {
/*1082*/     if (_isSpeaking) {
/*1083*/       _stopRequested = true;
/*1084*/       await _tts.stop();
/*1085*/       if (mounted) setState(() => _isSpeaking = false);
/*1086*/       return;
/*1087*/     }
/*1088*/     var voices = await _refreshPlayableVoices();
/*1089*/     if (!mounted) return;
/*1090*/     await showDialog<void>(
/*1091*/       context: context,
/*1092*/       builder: (ctx) => StatefulBuilder(
/*1093*/         builder: (ctx, setDialogState) => AlertDialog(
/*1094*/           title: Row(
/*1095*/             children: [
/*1096*/               const Expanded(child: Text('Audio News — Active Voices', style: TextStyle(color: KiColors.goldBright, fontWeight: FontWeight.bold, fontSize: 18))),
/*1097*/               IconButton(
/*1098*/                 tooltip: 'Refresh Playable Voices',
/*1099*/                 icon: const Icon(Icons.refresh_rounded, color: KiColors.goldBright),
/*1100*/                 onPressed: () async {
/*1101*/                   voices = await _refreshPlayableVoices();
/*1102*/                   setDialogState(() {});
/*1103*/                 },
/*1104*/               ),
/*1105*/             ],
/*1106*/           ),
/*1107*/           content: SizedBox(
/*1108*/             width: 440,
/*1109*/             child: voices.isEmpty
/*1110*/                 ? const Text(
/*1111*/                     'No installed voice pack found for this language on this device.\n\n1. Install free FOSS VoxSherpa-TTS (or download Bengali/Indian English voice data under Android Settings → Accessibility → Text-to-speech output).\n2. Tap the Refresh icon above.',
/*1112*/                     style: TextStyle(color: KiColors.tealTextSoft, fontSize: 15, height: 1.5),
/*1113*/                   )
/*1114*/                 : ListView.separated(
/*1115*/                     shrinkWrap: true,
/*1116*/                     itemCount: voices.length,
/*1117*/                     separatorBuilder: (_, __) => const Divider(color: KiColors.borderTeal),
/*1118*/                     itemBuilder: (_, i) {
/*1119*/                       final v = voices[i];
/*1120*/                       return ListTile(
/*1121*/                         leading: const Icon(Icons.record_voice_over_rounded, color: KiColors.goldBright),
/*1122*/                         title: Text(v['label'] ?? v['name']!, style: const TextStyle(color: KiColors.goldSoft, fontWeight: FontWeight.w600, fontSize: 15)),
/*1123*/                         subtitle: Text('Active & Ready • ${v['locale']}', style: const TextStyle(color: KiColors.tealTextSoft, fontSize: 12.5)),
/*1124*/                         onTap: () async {
/*1125*/                           Navigator.of(ctx).pop();
/*1126*/                           await _speakArticleInChunks(v);
/*1127*/                         },
/*1128*/                       );
/*1129*/                     },
/*1130*/                   ),
/*1131*/           ),
/*1132*/           actions: [
/*1133*/             TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('Close', style: TextStyle(color: KiColors.tealTextSoft))),
/*1134*/           ],
/*1135*/         ),
/*1136*/       ),
/*1137*/     );
/*1138*/   }
/*1139*/   List<String> _splitIntoSpeakableChunks(String text) {
/*1140*/     final sentences = text.split(RegExp(r'(?<=[।.!?])\s+'));
/*1141*/     final chunks = <String>[];
/*1142*/     final buf = StringBuffer();
/*1143*/     for (final s in sentences) {
/*1144*/       final clean = s.trim();
/*1145*/       if (clean.isEmpty) continue;
/*1146*/       if (buf.length + clean.length > 550 && buf.isNotEmpty) {
/*1147*/         chunks.add(buf.toString().trim());
/*1148*/         buf.clear();
/*1149*/       }
/*1150*/       buf.write('$clean ');
/*1151*/     }
/*1152*/     if (buf.isNotEmpty) chunks.add(buf.toString().trim());
/*1153*/     return chunks;
/*1154*/   }
Future<void> _speakArticleInChunks(Map<String, String> voice) async {
    _stopRequested = false;
    await _tts.stop();
    final locale = voice['locale'] ?? (widget.article.lang == 'bn' ? 'bn-IN' : 'en-IN');
    await _tts.setLanguage(locale);
    if ((voice['name'] ?? '').isNotEmpty) {
      await _tts.setVoice({'name': voice['name']!, 'locale': locale});
    }
    await _tts.setSpeechRate(widget.article.lang == 'bn' ? 0.45 : 0.48);
    await _tts.setPitch(1.0);
    final chunks = _splitIntoSpeakableChunks('${widget.article.headline}। ${widget.article.fullText}');
    if (mounted) setState(() => _isSpeaking = true);
    var completedAll = true;
    for (final chunk in chunks) {
      if (_stopRequested || !mounted) {
        completedAll = false;
        break;
      }
      final result = await _tts.speak(chunk);
      if (result != 1 && !kIsWeb) {
        completedAll = false;
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Selected voice could not play. Tap Refresh inside Audio News to pick another active voice.'), backgroundColor: KiColors.surfaceFocusTeal),
          );
        }
        break;
      }
    }
    final nextIndex = widget.currentIndex - 1;
    if (completedAll && !_stopRequested && mounted && !widget.openedFromBookmarks && nextIndex >= 0 && nextIndex < widget.homeArticles.length) {
      for (var tick = 0; tick < 40; tick++) {
        if (_stopRequested || !mounted) break;
        await Future<void>.delayed(const Duration(milliseconds: 250));
      }
      if (!_stopRequested && mounted) {
        final nextArticle = widget.homeArticles[nextIndex];
        await BookmarkStore.autoSaveOnOpen(nextArticle);
        if (!mounted || _stopRequested) return;
        Navigator.of(context).pushReplacement(
          MaterialPageRoute(
            builder: (_) => ArticleReaderScreen(
              article: nextArticle,
              openedFromBookmarks: false,
              homeArticles: widget.homeArticles,
              currentIndex: nextIndex,
              autoStartAudio: true,
              autoVoice: voice,
            ),
          ),
        );
        return;
      }
    }
    if (mounted) setState(() => _isSpeaking = false);
  }

  // === [19] ARTICLE DATE & TIME FORMATTER ===
  String _formatArticleDateTime(String rawIso) {
    final trimmed = rawIso.trim();
    if (trimmed.isEmpty) return '';
    final dt = DateTime.tryParse(trimmed)?.toLocal();
    if (dt == null) return '';
    const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    final hour12 = dt.hour % 12 == 0 ? 12 : dt.hour % 12;
    final min = dt.minute.toString().padLeft(2, '0');
    final amPm = dt.hour >= 12 ? 'PM' : 'AM';
    return '${dt.day.toString().padLeft(2, '0')} ${months[dt.month - 1]} ${dt.year}, $hour12:$min $amPm';
  }

  // === [20] ARTICLE READER LAYOUT: Scrollable Article ===
  @override
  Widget build(BuildContext context) {
    final isTvOrWide = MediaQuery.of(context).size.width >= 840;
    final dateTimeLine = _formatArticleDateTime(widget.article.publishedAt);
    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: false,
        titleSpacing: 8,
        title: Row(
          children: [
            IconButton(tooltip: 'Back', icon: const Icon(Icons.arrow_back_rounded, color: KiColors.tealTextSoft), onPressed: () => Navigator.of(context).pop()),
            ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                backgroundColor: _isSpeaking ? KiColors.goldAntique : KiColors.goldBright,
                foregroundColor: KiColors.bgDeepTeal,
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
              ),
              onPressed: _openAudioNewsPicker,
              icon: Icon(_isSpeaking ? Icons.stop_circle_rounded : Icons.volume_up_rounded, size: 20),
              label: Text(_isSpeaking ? 'Stop Audio' : 'Read News For Me', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14.5)),
            ),
          ],
        ),
        bottom: PreferredSize(preferredSize: const Size.fromHeight(1.5), child: Container(height: 1.5, color: KiColors.goldAntique.withValues(alpha: 0.6))),
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 820),
            child: SingleChildScrollView(
              padding: EdgeInsets.symmetric(horizontal: isTvOrWide ? 40 : 18, vertical: isTvOrWide ? 24 : 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(color: KiColors.surfaceTeal, borderRadius: BorderRadius.circular(6), border: Border.all(color: KiColors.goldAntique)),
                    child: Text(widget.article.source, style: TextStyle(color: KiColors.goldBright, fontSize: isTvOrWide ? 15 : 13.5, fontWeight: FontWeight.w600)),
                  ),
                  const SizedBox(height: 14),
                  Text(widget.article.headline, style: TextStyle(color: KiColors.goldSoft, fontSize: isTvOrWide ? 30 : 23, fontWeight: FontWeight.w700, height: 1.3)),
                  const SizedBox(height: 16),
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(color: KiColors.surfaceTeal, borderRadius: BorderRadius.circular(10), border: const Border(left: BorderSide(color: KiColors.goldBright, width: 3.5))),
                    child: Text(widget.article.gist, style: TextStyle(color: KiColors.tealTextSoft, fontSize: isTvOrWide ? 19 : 16, fontStyle: FontStyle.italic, height: 1.55)),
                  ),
                  const SizedBox(height: 22),
                  SelectableText.rich(
                    TextSpan(
                      children: [
                        if (dateTimeLine.isNotEmpty)
                          TextSpan(
                            text: '$dateTimeLine\n\n',
                            style: TextStyle(color: KiColors.goldBright, fontSize: isTvOrWide ? 16 : 14, fontWeight: FontWeight.w600, height: 1.5),
                          ),
                        TextSpan(
                          text: widget.article.fullText,
                          style: TextStyle(color: KiColors.goldSoft, fontSize: isTvOrWide ? 22 : 17.5, height: 1.72),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 28),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
