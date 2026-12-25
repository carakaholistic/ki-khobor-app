// === [01] IMPORTS: Core Dart, Flutter UI, HTTP, Offline Storage, Audio TTS, Fonts & Link Launcher ===
import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

// === [02] APP CONSTANTS & URLS: Feed, Version Check, Web App, APK Download & Limits (Zero API Keys Here) ===
const int kAppBuildNumber = int.fromEnvironment('APP_BUILD_NUMBER', defaultValue: 1);
const String kFeedUrl = 'https://carakaholistic.github.io/ki-khobor/feed.json';
const String kVersionCheckUrl = 'https://carakaholistic.github.io/ki-khobor-app/version.json';
const String kWebAppUrl = 'https://carakaholistic.github.io/ki-khobor-app/';
const String kApkDownloadUrl = 'https://github.com/carakaholistic/ki-khobor-app/releases/latest/download/ki-khobor.apk';
const String kPortalSyncUrl = String.fromEnvironment('PORTAL_SYNC_URL', defaultValue: '');
const String kBookmarksKey = 'ki_khobor_bookmarks_v1';
const String kCustomPortalsKey = 'ki_khobor_custom_portals_v1';
const String kCachedFeedKey = 'ki_khobor_cached_feed_v1';
const String kLastSuggestionMsKey = 'ki_khobor_last_suggestion_ms_v1';
const String kDismissedSuggestionsKey = 'ki_khobor_dismissed_suggestions_v1';
const int kSuggestionIntervalMs = 30 * 24 * 60 * 60 * 1000;
const MethodChannel kWakeLockChannel = MethodChannel('ki_khobor/wakelock');
const int kBookmarkExpireMs = 24 * 60 * 60 * 1000;
const int kHomeMaxAgeHours = 36;
const List<String> kBlockedDomains = ['.bd', 'prothomalo.com', 'bdnews24.com', 'thedailystar.net', 'jugantor.com', 'kalerkantho.com', 'ittefaq.com.bd', 'samakal.com', 'dhakatribune.com'];

// === [03] TEAL & GOLD COLOR PALETTE: High-Contrast Theme for Smartphone & Android TV ===
class KiColors {
  static const Color bgDeepTeal = Color(0xFF031F1E);
  static const Color surfaceTeal = Color(0xFF073332);
  static const Color surfaceFocusTeal = Color(0xFF0E4F4D);
  static const Color appBarTeal = Color(0xFF042A29);
  static const Color goldBright = Color(0xFFF5C84C);
  static const Color goldAntique = Color(0xFFD4AF37);
  static const Color goldSoft = Color(0xFFFFF7E0);
  static const Color tealTextSoft = Color(0xFFC2EAE6);
  static const Color borderTeal = Color(0xFF145957);
}

// === [04] APP ENTRY POINT ===
void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const KiKhoborApp());
}

// === [05] DATA MODELS: News Article & Offline Bookmark Record ===
class NewsArticle {
  final String id;
  final String headline;
  final String source;
  final String lang;
  final String publishedAt;
  final String gist;
  final String fullText;
  final String canonicalUrl;
  NewsArticle({
    required this.id,
    required this.headline,
    required this.source,
    required this.lang,
    required this.publishedAt,
    required this.gist,
    required this.fullText,
    required this.canonicalUrl,
  });
  bool isWithin36Hours() {
    final dt = DateTime.tryParse(publishedAt)?.toUtc();
    if (dt == null) return false;
    final diffHours = DateTime.now().toUtc().difference(dt).inMinutes / 60.0;
    return diffHours >= -2.0 && diffHours <= kHomeMaxAgeHours;
  }
  factory NewsArticle.fromJson(Map<String, dynamic> j) => NewsArticle(
        id: (j['id'] ?? '').toString(),
        headline: (j['headline'] ?? '').toString(),
        source: (j['source'] ?? '').toString(),
        lang: (j['lang'] ?? 'en').toString().toLowerCase(),
        publishedAt: (j['published_at'] ?? '').toString(),
        gist: (j['gist'] ?? '').toString(),
        fullText: (j['full_text'] ?? '').toString(),
        canonicalUrl: (j['canonical_url'] ?? '').toString(),
      );
  Map<String, dynamic> toJson() => {
        'id': id,
        'headline': headline,
        'source': source,
        'lang': lang,
        'published_at': publishedAt,
        'gist': gist,
        'full_text': fullText,
        'canonical_url': canonicalUrl,
      };
}
class BookmarkRecord {
  final NewsArticle article;
  final int clickedAtMs;
  final bool isPinned;
  BookmarkRecord({
    required this.article,
    required this.clickedAtMs,
    required this.isPinned,
  });
  factory BookmarkRecord.fromJson(Map<String, dynamic> j) => BookmarkRecord(
        article: NewsArticle.fromJson(j['article'] as Map<String, dynamic>),
        clickedAtMs: (j['clicked_at_ms'] ?? 0) as int,
        isPinned: (j['is_pinned'] ?? false) as bool,
      );
  Map<String, dynamic> toJson() => {
        'article': article.toJson(),
        'clicked_at_ms': clickedAtMs,
        'is_pinned': isPinned,
      };
  BookmarkRecord copyWith({bool? isPinned}) => BookmarkRecord(
        article: article,
        clickedAtMs: clickedAtMs,
        isPinned: isPinned ?? this.isPinned,
      );
}

// === [06] OFFLINE BOOKMARK STORAGE: Manual Save, 24-Hour Expiry, Heart Pin & Permanent Delete ===
class BookmarkStore {
  static Future<List<BookmarkRecord>> loadAndPurgeExpired() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(kBookmarksKey);
    if (raw == null || raw.isEmpty) return [];
    try {
      final list = (jsonDecode(raw) as List).map((e) => BookmarkRecord.fromJson(e as Map<String, dynamic>)).toList();
      final now = DateTime.now().millisecondsSinceEpoch;
      final valid = list.where((b) => b.isPinned || (now - b.clickedAtMs) <= kBookmarkExpireMs).toList();
      if (valid.length != list.length) {
        await _saveAll(valid);
      }
      valid.sort((a, b) => b.clickedAtMs.compareTo(a.clickedAtMs));
      return valid;
    } catch (_) {
      return [];
    }
  }
  static Future<void> _saveAll(List<BookmarkRecord> list) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(kBookmarksKey, jsonEncode(list.map((e) => e.toJson()).toList()));
  }
  static Future<BookmarkRecord> saveBookmark(NewsArticle article) async {
    final list = await loadAndPurgeExpired();
    final idx = list.indexWhere((b) => b.article.id == article.id);
    if (idx >= 0) return list[idx];
    final rec = BookmarkRecord(article: article, clickedAtMs: DateTime.now().millisecondsSinceEpoch, isPinned: false);
    list.insert(0, rec);
    await _saveAll(list);
    return rec;
  }
  static Future<bool> togglePin(String articleId, {NewsArticle? article}) async {
    final list = await loadAndPurgeExpired();
    final idx = list.indexWhere((b) => b.article.id == articleId);
    if (idx < 0) {
      if (article == null) return false;
      list.insert(0, BookmarkRecord(article: article, clickedAtMs: DateTime.now().millisecondsSinceEpoch, isPinned: true));
      await _saveAll(list);
      return true;
    }
    final nextPinned = !list[idx].isPinned;
    list[idx] = list[idx].copyWith(isPinned: nextPinned);
    await _saveAll(list);
    return nextPinned;
  }
  static Future<void> removePermanently(String articleId) async {
    final list = await loadAndPurgeExpired();
    list.removeWhere((b) => b.article.id == articleId);
    await _saveAll(list);
  }
}

// === [07] CUSTOM PORTAL MANAGER: Save Portals & Auto-Fetch With Flutter Web CORS Fallback ===
class CustomPortalStore {
  static bool isBlockedHost(String url) {
    final host = (Uri.tryParse(url)?.host ?? '').toLowerCase();
    if (host.isEmpty) return true;
    return kBlockedDomains.any((d) => host.endsWith(d) || host.contains(d));
  }
  static Future<List<String>> loadPortals() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getStringList(kCustomPortalsKey) ?? [];
  }
  static String normalizePortalDomain(String rawUrl) {
    final trimmed = rawUrl.trim().toLowerCase();
    if (trimmed.isEmpty) return '';
    final siteMatch = RegExp(r'site:([a-z0-9.-]+)').firstMatch(trimmed);
    var host = siteMatch != null
        ? siteMatch.group(1)!
        : (Uri.tryParse(trimmed.contains('://') ? trimmed : 'https://$trimmed')?.host.toLowerCase() ?? '');
    for (final prefix in ['www.', 'm.', 'amp.', 'feeds.', 'rss.', 'epaper.']) {
      if (host.startsWith(prefix)) {
        host = host.substring(prefix.length);
      }
    }
    return host;
  }

  static bool _domainsMatch(String a, String b) {
    if (a.isEmpty || b.isEmpty) return false;
    return a == b || a.endsWith('.$b') || b.endsWith('.$a');
  }

  static Future<String?> addPortalUrl(String rawInput, {Set<String> existingDomains = const {}}) async {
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
    final targetDomain = normalizePortalDomain(cleaned);
    final existing = await loadPortals();
    final alreadyPresent = existingDomains.any((d) => _domainsMatch(targetDomain, d)) ||
        existing.any((u) => _domainsMatch(targetDomain, normalizePortalDomain(u)));
    if (alreadyPresent) {
      return '__DUPLICATE__';
    }
    final discovered = await _discoverAllSectionFeeds(cleaned);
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
    unawaited(_syncFeedsAcrossDevices(targetDomain.isNotEmpty ? targetDomain : uri.host.replaceFirst('www.', ''), discovered));
    return null;
  }

  static Future<List<String>> _discoverAllSectionFeeds(String portalUrl) async {
    final baseUri = Uri.parse(portalUrl);
    final rootUri = Uri(scheme: baseUri.scheme, host: baseUri.host);
    final host = normalizePortalDomain(portalUrl);
    final validFeeds = <String>[];
    final seen = <String>{};
    bool isXmlFeed(String body) => body.contains('<item') || body.contains('<entry');

    final initialBody = await _fetchTextWithCorsFallback(portalUrl, timeout: const Duration(seconds: 6));
    if (initialBody != null && isXmlFeed(initialBody)) {
      seen.add(portalUrl);
      validFeeds.add(portalUrl);
    }

    final candidates = <String>[];
    if (initialBody != null && !isXmlFeed(initialBody)) {
      candidates.addAll(_extractFeedLinksFromHtml(baseUri, initialBody));
    }

    // Also inspect homepage if user entered a sub-page or single feed URL so all columns are discovered
    if (baseUri.path.isNotEmpty && baseUri.path != '/') {
      final homeBody = await _fetchTextWithCorsFallback(rootUri.toString(), timeout: const Duration(seconds: 5));
      if (homeBody != null && !isXmlFeed(homeBody)) {
        candidates.addAll(_extractFeedLinksFromHtml(rootUri, homeBody));
      }
    }

    // Follow RSS directory pages (e.g. /rss, /rss-feeds, /feeds) one level deep for all column feeds
    final dirPages = candidates
        .where((u) => !u.endsWith('.xml') && (u.toLowerCase().contains('/rss') || u.toLowerCase().contains('/feed')))
        .take(5)
        .toList();
    final dirBodies = await Future.wait(
      dirPages.map((u) => _fetchTextWithCorsFallback(u, timeout: const Duration(seconds: 5))),
    );
    for (var i = 0; i < dirPages.length; i++) {
      final dirUrl = dirPages[i];
      final dirBody = dirBodies[i];
      if (dirBody == null) continue;
      if (isXmlFeed(dirBody)) {
        if (seen.add(dirUrl)) validFeeds.add(dirUrl);
      } else {
        candidates.addAll(_extractFeedLinksFromHtml(Uri.parse(dirUrl), dirBody));
      }
    }

    // Probe comprehensive section & regional columns (National, International, Bengal, South Bengal, Kolkata, Howrah, etc.)
    const sectionPaths = [
      '/feed/',
      '/rss',
      '/rss.xml',
      '/feed.xml',
      '/atom.xml',
      '/news/rss',
      '/rss/national',
      '/rss/india',
      '/rss/international',
      '/rss/world',
      '/rss/west-bengal',
      '/rss/bengal',
      '/rss/south-bengal',
      '/rss/kolkata',
      '/rss/calcutta',
      '/rss/howrah',
      '/category/national/feed/',
      '/category/india/feed/',
      '/category/international/feed/',
      '/category/world/feed/',
      '/category/west-bengal/feed/',
      '/category/bengal/feed/',
      '/category/south-bengal/feed/',
      '/category/kolkata/feed/',
      '/category/howrah/feed/',
      '/section/india/feed/',
      '/section/world/feed/',
      '/section/cities/kolkata/feed/',
    ];
    for (final path in sectionPaths) {
      candidates.add(rootUri.resolve(path).toString());
    }

    // Validate discovered section feeds in parallel batches (cap at 25 columns per portal)
    final toCheck = <String>[];
    final queued = <String>{...seen};
    for (final url in candidates) {
      final lower = url.toLowerCase();
      if (lower.contains('/comments/') || lower.contains('comment')) continue;
      if (isBlockedHost(url) || !queued.add(url)) continue;
      toCheck.add(url);
      if (toCheck.length >= 36) break;
    }

    const batchSize = 6;
    for (var i = 0; i < toCheck.length && validFeeds.length < 25; i += batchSize) {
      final batch = toCheck.sublist(i, i + batchSize > toCheck.length ? toCheck.length : i + batchSize);
      final results = await Future.wait(
        batch.map((u) => _fetchTextWithCorsFallback(u, timeout: const Duration(seconds: 4))),
      );
      for (var j = 0; j < batch.length && validFeeds.length < 25; j++) {
        final body = results[j];
        if (body != null && isXmlFeed(body) && seen.add(batch[j])) {
          validFeeds.add(batch[j]);
        }
      }
    }

    // Guaranteed all-columns fallback via Google News site search if portal exposes no public RSS feeds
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
  static Future<String?> _fetchTextWithCorsFallback(String url, {Duration timeout = const Duration(seconds: 7)}) async {
    final headers = kIsWeb
        ? const <String, String>{}
        : const <String, String>{
            'User-Agent': 'Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36',
            'Accept': 'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8',
            'Accept-Language': 'en-IN,en;q=0.9,bn;q=0.8',
          };
    final candidates = kIsWeb
        ? <String>[
            'https://api.allorigins.win/raw?url=${Uri.encodeComponent(url)}',
            'https://corsproxy.io/?${Uri.encodeComponent(url)}',
            url,
          ]
        : <String>[
            url,
            'https://api.allorigins.win/raw?url=${Uri.encodeComponent(url)}',
          ];
    for (final target in candidates) {
      try {
        final useHeaders = target == url ? headers : const <String, String>{};
        final resp = await http.get(Uri.parse(target), headers: useHeaders).timeout(timeout);
        if (resp.statusCode == 200 && resp.bodyBytes.isNotEmpty) {
          return utf8.decode(resp.bodyBytes, allowMalformed: true);
        }
      } catch (_) {}
    }
    return null;
  }
  static Future<List<NewsArticle>> _fetchSingleCustomPortal(String portalUrl) async {
    if (isBlockedHost(portalUrl)) return const [];
    final collected = <NewsArticle>[];
    try {
      var body = await _fetchTextWithCorsFallback(portalUrl, timeout: const Duration(seconds: 5));
      if (body == null) return const [];
      if (!body.contains('<item') && !body.contains('<entry')) {
        final rssMatch = RegExp(r'''<link[^>]+type=["']application/(?:rss|atom)\+xml["'][^>]+href=["']([^"']+)["']''', caseSensitive: false).firstMatch(body);
        if (rssMatch != null) {
          final rssUrl = Uri.parse(portalUrl).resolve(rssMatch.group(1)!).toString();
          body = await _fetchTextWithCorsFallback(rssUrl, timeout: const Duration(seconds: 5)) ?? body;
        }
      }
      final fallbackHost = Uri.parse(portalUrl).host.replaceFirst('www.', '');
      final items = RegExp(r'<(?:item|entry)\b[^>]*>([\s\S]*?)</(?:item|entry)>', caseSensitive: false).allMatches(body);
      var count = 0;
      for (final m in items) {
        if (count >= 8) break;
        final block = m.group(1) ?? '';
        var title = _stripHtml(_extractTag(block, 'title'));
        final link = _extractLink(block);
        if (title.isEmpty || link.isEmpty || isBlockedHost(link)) continue;
        final pubRaw = _extractTag(block, 'pubDate').isNotEmpty ? _extractTag(block, 'pubDate') : _extractTag(block, 'updated');
        final pubIso = _parseToIso(pubRaw);

        // Extract real newspaper/source name instead of news.google.com
        var sourceName = _stripHtml(_extractTag(block, 'source'));
        final dashIdx = title.lastIndexOf(' - ');
        if (dashIdx > 15 && dashIdx < title.length - 3) {
          final trailingSource = title.substring(dashIdx + 3).trim();
          if (sourceName.isEmpty) sourceName = trailingSource;
          if (trailingSource.toLowerCase() == sourceName.toLowerCase()) {
            title = title.substring(0, dashIdx).trim();
          }
        }
        if (sourceName.isEmpty) {
          final siteMatch = RegExp(r'site:([a-zA-Z0-9.-]+)').firstMatch(portalUrl);
          sourceName = siteMatch != null ? siteMatch.group(1)!.replaceFirst('www.', '') : fallbackHost;
        }

        // Fast RSS-level summary on Home Screen; full article body is fetched on-demand when opened or read
        var rawDesc = _extractTag(block, 'content:encoded');
        if (rawDesc.isEmpty) rawDesc = _extractTag(block, 'description');
        if (rawDesc.isEmpty) rawDesc = _extractTag(block, 'summary');
        var desc = _stripHtml(rawDesc);
        if (desc.toLowerCase() == title.toLowerCase() || desc.toLowerCase() == '$title $sourceName'.toLowerCase() || desc.startsWith('http')) {
          desc = '';
        }
        final fullBody = desc.isNotEmpty ? desc : title;
        final isBn = RegExp(r'[\u0980-\u09FF]').hasMatch('$title $fullBody');
        final gistText = buildCleanGist(fullBody, title, isBn);
        final article = NewsArticle(
          id: 'custom_${link.hashCode.abs()}',
          headline: title,
          source: sourceName,
          lang: isBn ? 'bn' : 'en',
          publishedAt: pubIso,
          gist: gistText,
          fullText: fullBody,
          canonicalUrl: link,
        );
        if (article.isWithin36Hours()) {
          collected.add(article);
          count++;
        }
      }
    } catch (_) {}
    return collected;
  }
  static Future<List<NewsArticle>> fetchArticlesFromCustomPortals({
    Set<String> alreadyInBackendDomains = const {},
    Duration globalBudget = const Duration(seconds: 10),
  }) async {
    final portals = await loadPortals();
    if (portals.isEmpty) return const [];
    final activePortals = portals.where((p) {
      if (isBlockedHost(p)) return false;
      final dom = normalizePortalDomain(p);
      return !alreadyInBackendDomains.any((b) => _domainsMatch(dom, b));
    }).toList();
    if (activePortals.isEmpty) return const [];
    try {
      final perPortalLists = await Future.wait(
        activePortals.map(_fetchSingleCustomPortal),
      ).timeout(globalBudget, onTimeout: () => const <List<NewsArticle>>[]);
      return [for (final list in perPortalLists) ...list];
    } catch (_) {
      return const [];
    }
  }
  static Future<String> extractArticleBodyFromUrl(String url) async {
    final isGoogleNews = url.toLowerCase().contains('news.google.com');
    if (!isGoogleNews) {
      final html = await _fetchTextWithCorsFallback(url);
      if (html != null && html.isNotEmpty) {
        final ldBody = _extractJsonLdArticleBody(html);
        if (ldBody.length >= 160) return ldBody;

        final articleTag = RegExp(r'<article\b[^>]*>([\s\S]*?)</article>', caseSensitive: false).firstMatch(html)?.group(1) ?? html;
        final cleanedHtml = articleTag
            .replaceAll(RegExp(r'<(script|style|noscript|header|footer|nav|aside|form)\b[^>]*>[\s\S]*?</\1>', caseSensitive: false), ' ');
        final paragraphs = <String>[];
        final seen = <String>{};
        for (final m in RegExp(r'<p\b[^>]*>([\s\S]*?)</p>', caseSensitive: false).allMatches(cleanedHtml)) {
          final p = _stripHtml(m.group(1) ?? '');
          final low = p.toLowerCase();
          if (p.length < 40) continue;
          if (low.contains('cookie') || low.contains('all rights reserved') || low.contains('subscribe') || low.contains('sign in') || low.contains('privacy policy')) continue;
          if (seen.add(p)) paragraphs.add(p);
          if (paragraphs.length >= 18) break;
        }
        if (paragraphs.isNotEmpty && paragraphs.join('\n\n').length >= 160) {
          return paragraphs.join('\n\n');
        }
      }
    }

    // Fallback for Google News JS redirects & JS-heavy/Cloudflare news portals
    final readerText = await _fetchViaReaderProxy(url);
    if (readerText.length >= 120) return readerText;
    return '';
  }
  static String _extractJsonLdArticleBody(String html) {
    for (final m in RegExp(r'''<script[^>]+type=["']application/ld\+json["'][^>]*>([\s\S]*?)</script>''', caseSensitive: false).allMatches(html)) {
      try {
        final decoded = jsonDecode((m.group(1) ?? '').trim());
        final found = _findArticleBodyInJson(decoded);
        if (found.length >= 160) return found;
      } catch (_) {}
    }
    return '';
  }
  static String _findArticleBodyInJson(dynamic node) {
    if (node is Map) {
      final body = node['articleBody'];
      if (body is String && body.trim().length >= 160) {
        return _stripHtml(body);
      }
      for (final val in node.values) {
        final nested = _findArticleBodyInJson(val);
        if (nested.length >= 160) return nested;
      }
    } else if (node is List) {
      for (final item in node) {
        final nested = _findArticleBodyInJson(item);
        if (nested.length >= 160) return nested;
      }
    }
    return '';
  }
  static Future<String> _fetchViaReaderProxy(String url) async {
    try {
      final resp = await http.get(
        Uri.parse('https://r.jina.ai/$url'),
        headers: const {'Accept': 'text/plain'},
      ).timeout(const Duration(seconds: 12));
      if (resp.statusCode != 200 || resp.bodyBytes.isEmpty) return '';
      final raw = utf8.decode(resp.bodyBytes, allowMalformed: true);
      final marker = raw.indexOf('Markdown Content:');
      final content = marker != -1 ? raw.substring(marker + 17) : raw;
      final lines = <String>[];
      final seen = <String>{};
      for (final rawLine in content.split('\n')) {
        var line = rawLine.trim();
        if (line.isEmpty || line.startsWith('![') || line.startsWith('#') || line.startsWith('* ') || line.startsWith('- ') || line.startsWith('Title:') || line.startsWith('URL Source:') || line.startsWith('Published Time:')) continue;
        line = line.replaceAllMapped(RegExp(r'\[([^\]]+)\]\([^\)]+\)'), (m) => m.group(1) ?? '');
        line = _stripHtml(line);
        final low = line.toLowerCase();
        if (line.length < 45) continue;
        if (low.contains('cookie') || low.contains('subscribe') || low.contains('all rights reserved') || low.contains('sign in') || low.contains('privacy policy') || low.contains('advertisement')) continue;
        if (seen.add(line)) lines.add(line);
        if (lines.length >= 18) break;
      }
      return lines.join('\n\n');
    } catch (_) {
      return '';
    }
  }
  static const Set<String> _enStopWords = {
    'the', 'and', 'for', 'with', 'from', 'that', 'this', 'are', 'was', 'were',
    'has', 'have', 'had', 'not', 'but', 'its', 'into', 'over', 'after', 'about',
    'will', 'can', 'new', 'says', 'said', 'more', 'also', 'been', 'being',
    'their', 'there', 'they', 'them', 'what', 'when', 'where', 'which', 'while',
    'who', 'why', 'how', 'all', 'any', 'our', 'out', 'you', 'your', 'his', 'her',
    'she', 'him', 'one', 'two', 'may', 'now', 'than', 'then', 'just', 'like',
    'very', 'some', 'such', 'only', 'other', 'onto', 'upon', 'under', 'amid',
  };
  static const Set<String> _bnStopWords = {
    'এবং', 'করে', 'করা', 'করেছে', 'করেছেন', 'থেকে', 'জন্য', 'হয়েছে', 'হয়েছে',
    'হয়', 'হয়', 'হবে', 'নিয়ে', 'নিয়ে', 'কিন্তু', 'তবে', 'যদি', 'আর', 'এই', 'সেই',
    'একটি', 'এক', 'তার', 'তাদের', 'বলে', 'বলেন', 'জানিয়েছেন', 'জানিয়েছেন', 'জানানো',
    'তাঁর', 'তাঁদের', 'ওই', 'এখন', 'পরে', 'আগে', 'মধ্যে', 'সাথে', 'সঙ্গে', 'দিয়ে',
    'দিয়ে', 'নেই', 'নয়', 'নয়', 'কী', 'কি', 'কে', 'কেন', 'যেন', 'সব', 'কিছু',
    'অনেক', 'বেশি', 'কম', 'থাকে', 'থাকেন', 'বলেছেন', 'হল', 'হলো', 'ছিল', 'ছিলেন',
  };
  static final RegExp _enWordRe = RegExp(r'[a-zA-Z0-9]{3,}');
  static final RegExp _bnWordRe = RegExp(r'[\u0980-\u09FF]{2,}');
  static final RegExp _bnCharRe = RegExp(r'[\u0980-\u09FF]');
  static final RegExp _chromeUrlRe = RegExp(r'https?://|www\.|@[a-z0-9_]+|#[a-z0-9_\u0980-\u09FF]+|©|all rights reserved', caseSensitive: false);
  static final RegExp _chromeTimeRe = RegExp(r'\b\d{1,2}:\d{2}(?::\d{2})?\s*(?:am|pm|ist|utc|gmt)?\b|(?:\bist\b|\butc\b|\bgmt\b)|[০-৯]{1,2}:[০-৯]{2}', caseSensitive: false);
  static final RegExp _chromeDateRe = RegExp(
    r'\b(?:\d{1,2}[/-]\d{1,2}[/-]\d{2,4}|\d{4}-\d{2}-\d{2}|(?:jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)[a-z]*\s+\d{1,2},?\s+\d{4}|\d{1,2}\s+(?:jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)[a-z]*\s+\d{4})\b',
    caseSensitive: false,
  );
  static final RegExp _chromeMetaRe = RegExp(
    r'^\s*(?:(?:first\s+)?published|last\s+updated|updated|posted|written|edited|reported|compiled|curated|credits?|photo|image|video|source|courtesy|tags?|topics?|category|by\s+[a-z]|our\s+bureau|special\s+correspondent|staff\s+reporter|news\s+desk|web\s+desk|নিজস্ব\s*(?:সংবাদদাতা|প্রতিবেদন)|ওয়ে?ব\s*ডেস্ক|প্রকাশিত|আপডেট|প্রকাশের\s*সময়|প্রকাশের\s*সময়|ছবি\s*[:ঃ-]|সূত্র\s*[:ঃ-])',
    caseSensitive: false,
  );
  static final RegExp _chromePromoRe = RegExp(
    r'(?:\b(?:follow\s+us|share\s+(?:this|the|on)|subscribe|sign\s+up|join\s+our|download\s+(?:the|our)\s+app|click\s+here|tap\s+here|whatsapp\s+channel|telegram\s+channel|google\s+news|facebook|instagram|twitter|youtube|newsletter|advertisement|sponsored|must\s+read|read\s+(?:more|also)|also\s+read|related\s+(?:news|stories|articles)|trending\s+now|watch\s+(?:video|now|here)|stay\s+updated|get\s+the\s+latest|comment\s+below)\b|আরও\s*প[ড়ড়]ুন|আরো\s*প[ড়ড়]ুন|এটাও\s*প[ড়ড়]ুন|ফলো\s*করুন|শেয়?ার\s*করুন|সাবস্ক্রাইব|হোয়াটসঅ্যাপ\s*চ্যানেল|টেলিগ্রাম|গুগল\s*নিউজ|ভিডিও\s*দেখুন|দেখুন\s*ভিডিও|সম্পর্কিত\s*(?:খবর|প্রতিবেদন)|সংশ্লিষ্ট\s*খবর)',
    caseSensitive: false,
  );
  static final RegExp _chromeNavRe = RegExp(r'[|•]{2,}');
  static final RegExp _sentenceSplitRe = RegExp(r'(?<=[।.!?])\s+');
  static final RegExp _multiSpaceRe = RegExp(r'[ \t]{2,}');
  static final RegExp _sentenceEndRe = RegExp(r'[।.!?]$');
  static Set<String> _extractMeaningfulTokens(String text) {
    final tokens = <String>{};
    for (final m in _enWordRe.allMatches(text.toLowerCase())) {
      final w = m.group(0)!;
      if (!_enStopWords.contains(w)) tokens.add(w);
    }
    for (final m in _bnWordRe.allMatches(text)) {
      final w = m.group(0)!;
      if (!_bnStopWords.contains(w)) tokens.add(w);
    }
    return tokens;
  }
  static bool _tokensOverlap(Set<String> a, Set<String> b) {
    if (a.isEmpty || b.isEmpty) return false;
    final bStems = <String>{};
    for (final u in b) {
      final stemLen = _bnCharRe.hasMatch(u) ? 3 : 4;
      if (u.length >= stemLen) bStems.add(u.substring(0, stemLen));
    }
    for (final t in a) {
      if (b.contains(t)) return true;
      final stemLen = _bnCharRe.hasMatch(t) ? 3 : 4;
      if (t.length >= stemLen && bStems.contains(t.substring(0, stemLen))) return true;
    }
    return false;
  }
  static bool _isPublicationOrChromeSegment(String seg, {String source = ''}) {
    final s = seg.trim();
    if (s.isEmpty) return true;
    final low = s.toLowerCase();
    if (source.trim().isNotEmpty && low == source.trim().toLowerCase()) return true;
    if (_chromeUrlRe.hasMatch(s)) return true;
    if ((_chromeTimeRe.hasMatch(s) || _chromeDateRe.hasMatch(s)) && s.length < 130) return true;
    if (_chromeMetaRe.hasMatch(s) && s.length < 180) return true;
    if (_chromePromoRe.hasMatch(s) && s.length < 220) return true;
    if (_chromeNavRe.hasMatch(s) && s.length < 160) return true;
    return false;
  }
  static String cleanArticleBodyText(String rawText, {String headline = '', String source = ''}) {
    if (rawText.trim().isEmpty) return '';
    final normalized = rawText.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
    // Step 1: Strip publication/metadata/follow/share sentences within each paragraph
    final candidateParas = <String>[];
    for (final rawLine in normalized.split('\n')) {
      final trimmed = rawLine.trim();
      if (trimmed.isEmpty) continue;
      if (_isPublicationOrChromeSegment(trimmed, source: source)) continue;
      final parts = trimmed.split(_sentenceSplitRe);
      final keptParts = <String>[];
      for (final p in parts) {
        final seg = p.trim();
        if (seg.isEmpty) continue;
        if (_isPublicationOrChromeSegment(seg, source: source)) continue;
        keptParts.add(seg);
      }
      final joined = keptParts.join(' ').replaceAll(_multiSpaceRe, ' ').trim();
      if (joined.isNotEmpty) candidateParas.add(joined);
    }
    if (candidateParas.isEmpty) return '';
    // Step 2: Relevance coherence filter against caption and core narrative paragraphs
    final captionTokens = _extractMeaningfulTokens(headline);
    final coreTokens = <String>{...captionTokens};
    for (final p in candidateParas) {
      if (p.length >= 90) coreTokens.addAll(_extractMeaningfulTokens(p));
    }
    final cleanedParagraphs = <String>[];
    for (var i = 0; i < candidateParas.length; i++) {
      final p = candidateParas[i];
      final isEdge = (i == 0 || i == candidateParas.length - 1);
      final hasSentenceEnd = _sentenceEndRe.hasMatch(p);
      final pTokens = _extractMeaningfulTokens(p);
      // Drop short stray/unrelated phrases that bear no meaning to caption or story
      if (coreTokens.isNotEmpty && p.length < 110 && (!_tokensOverlap(pTokens, coreTokens))) {
        if (isEdge || !hasSentenceEnd || p.length < 65) continue;
      }
      cleanedParagraphs.add(p);
    }
    return cleanedParagraphs.isEmpty ? candidateParas.join('\n\n') : cleanedParagraphs.join('\n\n');
  }
  static bool hasHeadlineBodyRelevance(NewsArticle article) {
    final cleanedBody = cleanArticleBodyText(article.fullText, headline: article.headline, source: article.source);
    if (cleanedBody.trim().isEmpty) return false;
    final headlineTokens = _extractMeaningfulTokens(article.headline);
    if (headlineTokens.isEmpty) return true;
    final bodyTokens = _extractMeaningfulTokens(cleanedBody);
    return _tokensOverlap(headlineTokens, bodyTokens);
  }
  static String buildCleanGist(String body, String headline, bool isBn) {
    final flat = body.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (flat.isEmpty) return headline;
    final splitter = isBn ? RegExp(r'(?<=।)\s+') : RegExp(r'(?<=[.!?])\s+');
    final sentences = flat.split(splitter).map((s) => s.trim()).where((s) => s.length > 20).toList();
    if (sentences.isNotEmpty) {
      final summary = sentences.take(2).join(' ');
      return summary.length > 260 ? '${summary.substring(0, 257)}...' : summary;
    }
    return flat.length > 220 ? '${flat.substring(0, 217)}...' : flat;
  }
  static String _extractTag(String xml, String tag) {
    final m = RegExp('<$tag\\b[^>]*>([\\s\\S]*?)</$tag>', caseSensitive: false).firstMatch(xml);
    return (m?.group(1) ?? '').replaceAll(RegExp(r'<!\[CDATA\[|\]\]>'), '').trim();
  }
  static String _extractLink(String xml) {
    final direct = _extractTag(xml, 'link');
    if (direct.startsWith('http')) return direct;
    final attr = RegExp(r'''<link[^>]+href=["']([^"']+)["']''', caseSensitive: false).firstMatch(xml);
    return (attr?.group(1) ?? '').trim();
  }
  static String _stripHtml(String input) {
    var out = input;
    for (var i = 0; i < 2; i++) {
      out = out
          .replaceAll('&lt;', '<')
          .replaceAll('&gt;', '>')
          .replaceAll('&amp;', '&')
          .replaceAll('&quot;', '"')
          .replaceAll('&#39;', "'")
          .replaceAll('&apos;', "'")
          .replaceAll('&nbsp;', ' ');
    }
    return out
        .replaceAll(RegExp(r'<[^>]*>'), ' ')
        .replaceAll(RegExp(r'https?://\S+'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }
  static String _parseToIso(String raw) {
    if (raw.isEmpty) return DateTime.now().toUtc().toIso8601String();
    final iso = DateTime.tryParse(raw);
    if (iso != null) return iso.toUtc().toIso8601String();
    final m = RegExp(r'(\d{1,2})\s+([A-Za-z]{3})\s+(\d{4})\s+(\d{2}):(\d{2}):(\d{2})').firstMatch(raw);
    if (m != null) {
      const months = {'jan': 1, 'feb': 2, 'mar': 3, 'apr': 4, 'may': 5, 'jun': 6, 'jul': 7, 'aug': 8, 'sep': 9, 'oct': 10, 'nov': 11, 'dec': 12};
      final mon = months[m.group(2)!.toLowerCase()] ?? 1;
      return DateTime.utc(int.parse(m.group(3)!), mon, int.parse(m.group(1)!), int.parse(m.group(4)!), int.parse(m.group(5)!), int.parse(m.group(6)!)).toIso8601String();
    }
    return DateTime.now().toUtc().toIso8601String();
  }
}

// === [08] ROOT APPLICATION WIDGET & ANDROID TV SHORTCUTS ===
class KiKhoborApp extends StatelessWidget {
  const KiKhoborApp({super.key});
  @override
  Widget build(BuildContext context) {
    final baseTheme = ThemeData.dark(useMaterial3: true);
    return Shortcuts(
      shortcuts: <LogicalKeySet, Intent>{
        LogicalKeySet(LogicalKeyboardKey.select): const ActivateIntent(),
        LogicalKeySet(LogicalKeyboardKey.enter): const ActivateIntent(),
      },
      child: MaterialApp(
        title: 'Ki Khobor?',
        debugShowCheckedModeBanner: false,
        theme: baseTheme.copyWith(
          scaffoldBackgroundColor: KiColors.bgDeepTeal,
          colorScheme: const ColorScheme.dark(
            primary: KiColors.goldBright,
            onPrimary: KiColors.bgDeepTeal,
            secondary: KiColors.goldAntique,
            onSecondary: KiColors.bgDeepTeal,
            surface: KiColors.surfaceTeal,
            onSurface: KiColors.goldSoft,
          ),
          textTheme: GoogleFonts.notoSansBengaliTextTheme(baseTheme.textTheme).apply(
            bodyColor: KiColors.goldSoft,
            displayColor: KiColors.goldSoft,
          ),
          appBarTheme: const AppBarTheme(
            backgroundColor: KiColors.appBarTeal,
            foregroundColor: KiColors.goldBright,
            elevation: 0,
            surfaceTintColor: Colors.transparent,
          ),
          dialogTheme: DialogThemeData(
            backgroundColor: KiColors.surfaceTeal,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
              side: const BorderSide(color: KiColors.goldAntique, width: 1.5),
            ),
          ),
        ),
        home: const HomeFeedScreen(),
      ),
    );
  }
}

// === [09] ANDROID TV D-PAD FOCUS CARD: Golden Highlight & Smooth Auto-Scroll ===
class TvFocusableCard extends StatefulWidget {
  final Widget child;
  final VoidCallback onTap;
  final BorderRadius borderRadius;
  const TvFocusableCard({
    super.key,
    required this.child,
    required this.onTap,
    this.borderRadius = const BorderRadius.all(Radius.circular(12)),
  });
  @override
  State<TvFocusableCard> createState() => _TvFocusableCardState();
}
class _TvFocusableCardState extends State<TvFocusableCard> {
  bool _focused = false;
  @override
  Widget build(BuildContext context) {
    return Focus(
      onFocusChange: (hasFocus) {
        final isDpad = FocusManager.instance.highlightMode == FocusHighlightMode.traditional;
        final nextFocused = hasFocus && isDpad;
        if (_focused != nextFocused) {
          setState(() => _focused = nextFocused);
        }
        if (nextFocused) {
          Scrollable.ensureVisible(context, duration: const Duration(milliseconds: 220), alignment: 0.35, curve: Curves.easeOut);
        }
      },
      onKeyEvent: (_, event) {
        if (event is KeyDownEvent && (event.logicalKey == LogicalKeyboardKey.select || event.logicalKey == LogicalKeyboardKey.enter)) {
          widget.onTap();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: InkWell(
        canRequestFocus: false,
        onTap: widget.onTap,
        borderRadius: widget.borderRadius,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          decoration: BoxDecoration(
            color: _focused ? KiColors.surfaceFocusTeal : KiColors.surfaceTeal,
            borderRadius: widget.borderRadius,
            border: Border.all(color: _focused ? KiColors.goldBright : KiColors.borderTeal, width: _focused ? 3.0 : 1.2),
            boxShadow: _focused ? [BoxShadow(color: KiColors.goldBright.withValues(alpha: 0.28), blurRadius: 14, spreadRadius: 1)] : null,
          ),
          child: widget.child,
        ),
      ),
    );
  }
}

// === [10] HOME SCREEN: 36-Hour Feed, Sticky Update Banner, Language Filter & Custom Portals ===
class HomeFeedScreen extends StatefulWidget {
  const HomeFeedScreen({super.key});
  @override
  State<HomeFeedScreen> createState() => _HomeFeedScreenState();
}
class _HomeFeedScreenState extends State<HomeFeedScreen> {
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();
  List<NewsArticle> _articles = [];
  bool _loading = true;
  String? _error;
  Timer? _autoTimer;
  String _selectedLanguage = 'all';
  String _selectedSource = 'all';
  List<String> _backendPortalNames = [];
  Set<String> _backendPortalDomains = {};
  bool _suggestionCheckedThisSession = false;
  bool _showUpdateBanner = false;
  String _latestApkUrl = kApkDownloadUrl;
  Set<String> _bookmarkedIds = {};
  String get _selectedLanguageLabel => _selectedLanguage == 'bn' ? 'Bengali' : (_selectedLanguage == 'en' ? 'English' : 'All');
  String get _selectedSourceLabel => _selectedSource == 'all' ? 'All' : _selectedSource;
  List<String> get _availableSources {
    final map = <String, String>{};
    for (final name in _backendPortalNames) {
      final clean = name.trim();
      if (clean.isNotEmpty) map.putIfAbsent(clean.toLowerCase(), () => clean);
    }
    for (final a in _articles) {
      final clean = a.source.trim();
      if (clean.isNotEmpty) map.putIfAbsent(clean.toLowerCase(), () => clean);
    }
    final list = map.values.toList()..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    return list;
  }
  Set<String> get _allKnownDomains {
    final domains = <String>{..._backendPortalDomains};
    for (final a in _articles) {
      final dom = CustomPortalStore.normalizePortalDomain(a.canonicalUrl);
      if (dom.isNotEmpty) domains.add(dom);
    }
    return domains;
  }
  List<NewsArticle> get _filteredArticles {
    return _articles.where((a) {
      final langOk = _selectedLanguage == 'all' || a.lang == _selectedLanguage;
      final sourceOk = _selectedSource == 'all' || a.source.trim().toLowerCase() == _selectedSource.trim().toLowerCase();
      return langOk && sourceOk;
    }).toList();
  }
  @override
  void initState() {
    super.initState();
    _initAndFetch();
    _checkForAppUpdate();
    _autoTimer = Timer.periodic(const Duration(minutes: 15), (_) => _fetchFeed(silent: true));
  }
  @override
  void dispose() {
    _autoTimer?.cancel();
    super.dispose();
  }
  Future<void> _refreshBookmarkedIds() async {
    final items = await BookmarkStore.loadAndPurgeExpired();
    if (mounted) {
      setState(() => _bookmarkedIds = items.map((b) => b.article.id).toSet());
    }
  }
  Future<void> _initAndFetch() async {
    await _refreshBookmarkedIds();
    await _loadCachedFeedFirst();
    await _fetchFeed(silent: _articles.isNotEmpty);
  }
  Future<void> _loadCachedFeedFirst() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(kCachedFeedKey);
      if (raw == null || raw.isEmpty) return;
      final data = jsonDecode(raw) as Map<String, dynamic>;
      _parseBackendPortals(data);
      final cachedList = (data['articles'] as List? ?? [])
          .map((e) => NewsArticle.fromJson(e as Map<String, dynamic>))
          .where((a) => a.headline.isNotEmpty && a.fullText.isNotEmpty && a.isWithin36Hours() && CustomPortalStore.hasHeadlineBodyRelevance(a))
          .toList();
      if (cachedList.isNotEmpty && mounted) {
        cachedList.sort((a, b) => b.publishedAt.compareTo(a.publishedAt));
        setState(() {
          _articles = cachedList;
          _loading = false;
        });
      }
    } catch (_) {}
  }
  void _parseBackendPortals(Map<String, dynamic> data) {
    final rawPortals = data['portals'];
    if (rawPortals is List) {
      final names = <String>[];
      final domains = <String>{};
      for (final item in rawPortals) {
        if (item is Map) {
          final n = (item['name'] ?? '').toString().trim();
          final d = CustomPortalStore.normalizePortalDomain((item['domain'] ?? '').toString());
          if (n.isNotEmpty) names.add(n);
          if (d.isNotEmpty) domains.add(d);
        }
      }
      _backendPortalNames = names;
      _backendPortalDomains = domains;
    }
  }
  Future<void> _checkForAppUpdate() async {
    if (kIsWeb) return;
    try {
      final res = await http.get(Uri.parse('$kVersionCheckUrl?t=${DateTime.now().millisecondsSinceEpoch}')).timeout(const Duration(seconds: 6));
      if (res.statusCode != 200) return;
      final data = jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>;
      final remoteBuild = int.tryParse((data['version_code'] ?? '0').toString()) ?? 0;
      final remoteApk = (data['apk_url'] ?? kApkDownloadUrl).toString();
      if (remoteBuild > kAppBuildNumber && mounted) {
        setState(() {
          _showUpdateBanner = true;
          _latestApkUrl = remoteApk;
        });
      }
    } catch (_) {}
  }
  Future<void> _startBackgroundUpdate() async {
    setState(() => _showUpdateBanner = false);
    if (mounted) {
      var dialogOpen = true;
      BuildContext? dlgCtx;
      final popupFuture = showDialog<void>(
        context: context,
        barrierDismissible: true,
        builder: (ctx) {
          dlgCtx = ctx;
          return const AlertDialog(
            content: Text(
              'You will be now redirected to download the latest update. Grant all permissions to the prompts for safely allowing latest app version update.',
              textAlign: TextAlign.center,
              style: TextStyle(color: KiColors.goldSoft, fontSize: 16, height: 1.45),
            ),
          );
        },
      ).then((_) => dialogOpen = false);
      await Future<void>.delayed(const Duration(seconds: 7));
      if (dialogOpen && dlgCtx != null && dlgCtx!.mounted) {
        Navigator.of(dlgCtx!).pop();
      }
      await popupFuture;
    }
    final uri = Uri.parse(_latestApkUrl);
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }
  Future<void> _fetchFeed({bool silent = false}) async {
    if (!silent) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    final hardDeadline = DateTime.now().add(const Duration(seconds: 26));
    try {
      final res = await http
          .get(Uri.parse('$kFeedUrl?t=${DateTime.now().millisecondsSinceEpoch}'))
          .timeout(const Duration(seconds: 8));
      if (res.statusCode != 200) throw Exception('HTTP ${res.statusCode}');
      final bodyText = utf8.decode(res.bodyBytes);
      final data = jsonDecode(bodyText) as Map<String, dynamic>;
      _parseBackendPortals(data);
      unawaited(SharedPreferences.getInstance().then((prefs) => prefs.setString(kCachedFeedKey, bodyText)));

      final list = (data['articles'] as List? ?? [])
          .map((e) => NewsArticle.fromJson(e as Map<String, dynamic>))
          .where((a) => a.headline.isNotEmpty && a.fullText.isNotEmpty && a.isWithin36Hours() && CustomPortalStore.hasHeadlineBodyRelevance(a))
          .toList();
      list.sort((a, b) => b.publishedAt.compareTo(a.publishedAt));
      if (mounted) {
        setState(() {
          _articles = list;
          _loading = false;
          _error = null;
        });
      }

      // Check monthly Kolkata news-source suggestion (at most once every 30 days)
      if (!_suggestionCheckedThisSession && data['suggested_source'] != null) {
        _suggestionCheckedThisSession = true;
        unawaited(_maybeShowMonthlySourceSuggestion(data['suggested_source']));
      }

      // Fetch any custom portals not already covered by backend in parallel within strict time budget
      final remainingMs = hardDeadline.difference(DateTime.now()).inMilliseconds;
      if (remainingMs > 1500) {
        final budgetMs = remainingMs > 10000 ? 10000 : remainingMs;
        final customList = await CustomPortalStore.fetchArticlesFromCustomPortals(
          alreadyInBackendDomains: _backendPortalDomains,
          globalBudget: Duration(milliseconds: budgetMs),
        );
        if (customList.isNotEmpty && mounted) {
          final merged = List<NewsArticle>.from(list);
          final seenUrls = merged.map((a) => a.canonicalUrl).toSet();
          for (final c in customList) {
            if (!seenUrls.contains(c.canonicalUrl)) {
              merged.add(c);
              seenUrls.add(c.canonicalUrl);
            }
          }
          merged.sort((a, b) => b.publishedAt.compareTo(a.publishedAt));
          setState(() {
            _articles = merged;
            _loading = false;
          });
        }
      }
    } catch (_) {
      if (mounted && !silent) {
        setState(() {
          _loading = false;
          if (_articles.isEmpty) {
            _error = 'Unable to retrieve live feed. Check internet or open Bookmark for offline reading.';
          }
        });
      }
    }
  }
  Future<void> _maybeShowMonthlySourceSuggestion(dynamic rawSuggestion) async {
    if (rawSuggestion is! Map) return;
    final name = (rawSuggestion['name'] ?? '').toString().trim();
    final url = (rawSuggestion['url'] ?? '').toString().trim();
    if (name.isEmpty || url.isEmpty) return;
    final domain = CustomPortalStore.normalizePortalDomain(url);
    if (domain.isEmpty || CustomPortalStore.isBlockedHost(url)) return;
    if (_allKnownDomains.any((d) => d == domain || d.endsWith('.$domain') || domain.endsWith('.$d'))) return;

    final prefs = await SharedPreferences.getInstance();
    final existingCustom = await CustomPortalStore.loadPortals();
    if (existingCustom.any((u) => CustomPortalStore.normalizePortalDomain(u) == domain)) return;

    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final lastShownMs = prefs.getInt(kLastSuggestionMsKey) ?? 0;
    if (lastShownMs > 0 && (nowMs - lastShownMs) < kSuggestionIntervalMs) return;

    final dismissed = prefs.getStringList(kDismissedSuggestionsKey) ?? <String>[];
    if (dismissed.contains(domain)) return;

    await prefs.setInt(kLastSuggestionMsKey, nowMs);
    if (!mounted) return;
    final accepted = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('New News Source Found', textAlign: TextAlign.center, style: TextStyle(color: KiColors.goldBright, fontWeight: FontWeight.bold)),
        content: Text(
          '$name news-source has been found online. Would you like to add it to the news-articles database?',
          textAlign: TextAlign.center,
          style: const TextStyle(color: KiColors.goldSoft, fontSize: 16, height: 1.45),
        ),
        actionsAlignment: MainAxisAlignment.center,
        actions: [
          OutlinedButton(
            style: OutlinedButton.styleFrom(foregroundColor: KiColors.tealTextSoft, side: const BorderSide(color: KiColors.goldAntique)),
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('No', style: TextStyle(fontWeight: FontWeight.w600)),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: KiColors.goldBright, foregroundColor: KiColors.bgDeepTeal),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Yes', style: TextStyle(fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );
    if (accepted == true) {
      final err = await CustomPortalStore.addPortalUrl(url, existingDomains: _allKnownDomains);
      if (err == null && mounted) {
        await _fetchFeed();
      }
    } else if (accepted == false) {
      dismissed.add(domain);
      await prefs.setStringList(kDismissedSuggestionsKey, dismissed);
    }
  }
  Future<void> _bookmarkArticle(NewsArticle article) async {
    await BookmarkStore.saveBookmark(article);
    if (mounted) {
      setState(() => _bookmarkedIds.add(article.id));
    }
  }
  Future<void> _openArticle(NewsArticle article) async {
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
    await _refreshBookmarkedIds();
  }

  // === [11] HAMBURGER MENU DIALOG: Filter News Language (All / Bengali / English) ===
  void _showLanguageFilterDialog() {
    Navigator.of(context).pop();
    final options = <Map<String, String>>[
      {'code': 'all', 'label': 'All', 'desc': 'Show both Bengali and English news'},
      {'code': 'bn', 'label': 'Bengali', 'desc': 'Show Bengali news articles only'},
      {'code': 'en', 'label': 'English', 'desc': 'Show English news articles only'},
    ];
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Filter News Language', textAlign: TextAlign.center, style: TextStyle(color: KiColors.goldBright, fontWeight: FontWeight.bold)),
        actionsAlignment: MainAxisAlignment.center,
        content: SizedBox(
          width: 380,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: options.map((opt) {
              final isSelected = _selectedLanguage == opt['code'];
              return ListTile(
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                tileColor: isSelected ? KiColors.surfaceFocusTeal : Colors.transparent,
                leading: Icon(isSelected ? Icons.radio_button_checked_rounded : Icons.radio_button_off_rounded, color: KiColors.goldBright),
                title: Text(opt['label']!, style: TextStyle(color: isSelected ? KiColors.goldBright : KiColors.goldSoft, fontSize: 17, fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500)),
                subtitle: Text(opt['desc']!, style: const TextStyle(color: KiColors.tealTextSoft, fontSize: 12.5)),
                onTap: () {
                  setState(() => _selectedLanguage = opt['code']!);
                  Navigator.of(ctx).pop();
                },
              );
            }).toList(),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('Cancel', style: TextStyle(color: KiColors.tealTextSoft))),
        ],
      ),
    );
  }

  // === [11B] HAMBURGER MENU DIALOG: Filter News Source (Scrollable Radio List) ===
  void _showSourceFilterDialog() {
    Navigator.of(context).pop();
    final sources = <String>['all', ..._availableSources];
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Filter News Source', textAlign: TextAlign.center, style: TextStyle(color: KiColors.goldBright, fontWeight: FontWeight.bold)),
        actionsAlignment: MainAxisAlignment.center,
        content: SizedBox(
          width: 380,
          height: 360,
          child: ListView.builder(
            shrinkWrap: true,
            itemCount: sources.length,
            itemBuilder: (_, i) {
              final code = sources[i];
              final label = code == 'all' ? 'All' : code;
              final isSelected = _selectedSource.toLowerCase() == code.toLowerCase();
              return ListTile(
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                tileColor: isSelected ? KiColors.surfaceFocusTeal : Colors.transparent,
                leading: Icon(isSelected ? Icons.radio_button_checked_rounded : Icons.radio_button_off_rounded, color: KiColors.goldBright),
                title: Text(label, style: TextStyle(color: isSelected ? KiColors.goldBright : KiColors.goldSoft, fontSize: 16.5, fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500)),
                onTap: () {
                  setState(() => _selectedSource = code);
                  Navigator.of(ctx).pop();
                },
              );
            },
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('Cancel', style: TextStyle(color: KiColors.tealTextSoft))),
        ],
      ),
    );
  }

  // === [12] HAMBURGER MENU DIALOG: Add News Portal (Rectangular Input Box + Enter) ===
  void _showAddPortalDialog() {
    Navigator.of(context).pop();
    final controller = TextEditingController();
String? errorMsg;
    var isScanning = false;
    Future<void> submitPortal(BuildContext ctx, StateSetter setDlgState) async {
      if (isScanning) return;
      setDlgState(() {
        isScanning = true;
        errorMsg = null;
      });
      final err = await CustomPortalStore.addPortalUrl(controller.text, existingDomains: _allKnownDomains);
      if (err == '__DUPLICATE__') {
        if (ctx.mounted) Navigator.of(ctx).pop();
        return;
      }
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
      Navigator.of(ctx).pop();
      await _fetchFeed();
    }
    showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlgState) => AlertDialog(
          title: const Text('Add New News Portal', textAlign: TextAlign.center, style: TextStyle(color: KiColors.goldBright, fontWeight: FontWeight.bold)),
          actionsAlignment: MainAxisAlignment.center,
          content: SizedBox(
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                const Text(
                  'Enter the link of the news portal/feed from which you would like to view the news',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: KiColors.goldSoft, fontSize: 15.5, height: 1.45),
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: controller,
                  autofocus: true,
                  style: const TextStyle(color: KiColors.goldSoft, fontSize: 15),
                  cursorColor: KiColors.goldBright,
                  textInputAction: TextInputAction.done,
                  onSubmitted: (_) => submitPortal(ctx, setDlgState),
                  decoration: InputDecoration(
                    filled: true,
                    fillColor: KiColors.bgDeepTeal,
                    hintText: 'https://...',
                    hintStyle: TextStyle(color: KiColors.tealTextSoft.withValues(alpha: 0.6)),
                    errorText: errorMsg,
                    errorStyle: const TextStyle(color: KiColors.goldBright),
                    enabledBorder: const OutlineInputBorder(borderRadius: BorderRadius.zero, borderSide: BorderSide(color: KiColors.goldAntique, width: 1.5)),
                    focusedBorder: const OutlineInputBorder(borderRadius: BorderRadius.zero, borderSide: BorderSide(color: KiColors.goldBright, width: 2.2)),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('Cancel', style: TextStyle(color: KiColors.tealTextSoft))),
ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: KiColors.goldBright, foregroundColor: KiColors.bgDeepTeal),
              onPressed: isScanning ? null : () => submitPortal(ctx, setDlgState),
              child: isScanning
                  ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2.2, color: KiColors.bgDeepTeal))
                  : const Text('Enter', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15.5)),
            ),
          ],
        ),
      ),
    );
  }

  // === [13] HAMBURGER MENU DIALOG: Web App Link (Browser Copy Link + APK Download) ===
  void _showWebAppAndDownloadDialog() {
    Navigator.of(context).pop();
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Web App Link', textAlign: TextAlign.center, style: TextStyle(color: KiColors.goldBright, fontWeight: FontWeight.bold)),
        actionsAlignment: MainAxisAlignment.center,
        content: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text('Open this app in any browser', textAlign: TextAlign.center, style: TextStyle(color: KiColors.goldSoft, fontSize: 16.5, fontWeight: FontWeight.w600)),
              const SizedBox(height: 6),
              const SelectableText(kWebAppUrl, textAlign: TextAlign.center, style: TextStyle(color: KiColors.tealTextSoft, fontSize: 13.5)),
              const SizedBox(height: 10),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(foregroundColor: KiColors.goldBright, side: const BorderSide(color: KiColors.goldBright, width: 1.4)),
                onPressed: () {
                  Clipboard.setData(const ClipboardData(text: kWebAppUrl));
                  Navigator.of(ctx).pop();
                },
                icon: const Icon(Icons.copy_rounded, size: 18),
                label: const Text('Copy Link', style: TextStyle(fontWeight: FontWeight.bold)),
              ),
              const Padding(padding: EdgeInsets.symmetric(vertical: 14), child: Divider(color: KiColors.borderTeal)),
              const Text('Want to download the app?', textAlign: TextAlign.center, style: TextStyle(color: KiColors.goldSoft, fontSize: 16.5, fontWeight: FontWeight.w600)),
              const SizedBox(height: 10),
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(backgroundColor: KiColors.goldBright, foregroundColor: KiColors.bgDeepTeal),
                onPressed: () async {
                  final uri = Uri.parse(kApkDownloadUrl);
                  final launched = await launchUrl(uri, mode: LaunchMode.externalApplication);
                  if (!launched) {
                    await Clipboard.setData(const ClipboardData(text: kApkDownloadUrl));
                  }
                  if (ctx.mounted) Navigator.of(ctx).pop();
                },
                icon: const Icon(Icons.download_rounded, size: 20),
                label: const Text('Click here', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15.5)),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('Close', style: TextStyle(color: KiColors.tealTextSoft))),
        ],
      ),
    );
  }

  // === [14] HOME SCREEN BUILD: Top Bar, Hamburger Drawer, Feed Body & Floating Sticky Update Tab ===
  @override
  Widget build(BuildContext context) {
    final isTvOrWide = MediaQuery.of(context).size.width >= 840;
    return Scaffold(
      key: _scaffoldKey,
      appBar: AppBar(
        title: Row(
          children: [
            ClipRRect(borderRadius: BorderRadius.circular(8), child: Image.asset('assets/app_icon.png', width: 32, height: 32, fit: BoxFit.cover)),
            const SizedBox(width: 10),
            Text('Ki Khobor?', style: TextStyle(color: KiColors.goldBright, fontWeight: FontWeight.w700, fontSize: isTvOrWide ? 26 : 21, letterSpacing: 0.2)),
            if (_selectedLanguage != 'all') ...[
              const SizedBox(width: 10),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(color: KiColors.surfaceFocusTeal, borderRadius: BorderRadius.circular(6), border: Border.all(color: KiColors.goldAntique)),
                child: Text(_selectedLanguageLabel, style: const TextStyle(color: KiColors.goldBright, fontSize: 12, fontWeight: FontWeight.w600)),
              ),
            ],
            if (_selectedSource != 'all') ...[
              const SizedBox(width: 8),
              Flexible(
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  decoration: BoxDecoration(color: KiColors.surfaceFocusTeal, borderRadius: BorderRadius.circular(6), border: Border.all(color: KiColors.goldAntique)),
                  child: Text(_selectedSourceLabel, overflow: TextOverflow.ellipsis, maxLines: 1, style: const TextStyle(color: KiColors.goldBright, fontSize: 12, fontWeight: FontWeight.w600)),
                ),
              ),
            ],
          ],
        ),
        bottom: PreferredSize(preferredSize: const Size.fromHeight(1.5), child: Container(height: 1.5, color: KiColors.goldAntique.withValues(alpha: 0.6))),
        actions: [
          IconButton(tooltip: 'Refresh News', icon: const Icon(Icons.refresh_rounded, color: KiColors.goldBright, size: 26), onPressed: _fetchFeed),
          IconButton(tooltip: 'Menu', icon: const Icon(Icons.menu_rounded, color: KiColors.goldBright, size: 28), onPressed: () => _scaffoldKey.currentState?.openEndDrawer()),
          const SizedBox(width: 6),
        ],
      ),
      endDrawer: Drawer(
        backgroundColor: KiColors.appBarTeal,
        child: SafeArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                padding: const EdgeInsets.fromLTRB(20, 22, 20, 18),
                decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: KiColors.goldAntique, width: 1.2))),
                child: Row(
                  children: [
                    ClipRRect(borderRadius: BorderRadius.circular(10), child: Image.asset('assets/app_icon.png', width: 44, height: 44, fit: BoxFit.cover)),
                    const SizedBox(width: 12),
                    const Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Ki Khobor?', style: TextStyle(color: KiColors.goldBright, fontSize: 22, fontWeight: FontWeight.bold)),
                        Text('Fresh News From Last 24 Hours', style: TextStyle(color: KiColors.tealTextSoft, fontSize: 12.5)),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 10),
              ListTile(
                leading: const Icon(Icons.bookmarks_rounded, color: KiColors.goldBright),
                title: const Text('Bookmarked', style: TextStyle(color: KiColors.goldSoft, fontSize: 18, fontWeight: FontWeight.w600)),
                subtitle: const Text('Offline articles with 24h auto-clear & heart pinning to keep permanently!', style: TextStyle(color: KiColors.tealTextSoft, fontSize: 13)),
                onTap: () async {
                  Navigator.of(context).pop();
                  await Navigator.of(context).push(MaterialPageRoute(builder: (_) => BookmarksScreen(homeArticles: _filteredArticles)));
                  await _refreshBookmarkedIds();
                },
              ),
              const Divider(color: KiColors.borderTeal, indent: 16, endIndent: 16),
              ListTile(
                leading: const Icon(Icons.translate_rounded, color: KiColors.goldBright),
                title: const Text('Filter News Language', style: TextStyle(color: KiColors.goldSoft, fontSize: 17, fontWeight: FontWeight.w600)),
                subtitle: Text('Showing: $_selectedLanguageLabel', style: const TextStyle(color: KiColors.tealTextSoft, fontSize: 13)),
                onTap: _showLanguageFilterDialog,
              ),
              const Divider(color: KiColors.borderTeal, indent: 16, endIndent: 16),
              ListTile(
                leading: const Icon(Icons.newspaper_rounded, color: KiColors.goldBright),
                title: const Text('Filter News Source', style: TextStyle(color: KiColors.goldSoft, fontSize: 17, fontWeight: FontWeight.w600)),
                subtitle: Text('Showing: $_selectedSourceLabel', style: const TextStyle(color: KiColors.tealTextSoft, fontSize: 13)),
                onTap: _showSourceFilterDialog,
              ),
              const Divider(color: KiColors.borderTeal, indent: 16, endIndent: 16),
              ListTile(
                leading: const Icon(Icons.add_circle_outline_rounded, color: KiColors.goldAntique),
                title: const Text('Add New News Portal', style: TextStyle(color: KiColors.goldSoft, fontSize: 17, fontWeight: FontWeight.w600)),
                subtitle: const Text('Enter any official news portal or RSS feed link', style: TextStyle(color: KiColors.tealTextSoft, fontSize: 13)),
                onTap: _showAddPortalDialog,
              ),
              const Divider(color: KiColors.borderTeal, indent: 16, endIndent: 16),
              ListTile(
                leading: const Icon(Icons.laptop_mac_rounded, color: KiColors.goldAntique),
                title: const Text('Web App Link', style: TextStyle(color: KiColors.goldSoft, fontSize: 17, fontWeight: FontWeight.w600)),
                subtitle: const Text('Open in browser or download the .apk', style: TextStyle(color: KiColors.tealTextSoft, fontSize: 13)),
                onTap: _showWebAppAndDownloadDialog,
              ),
            ],
          ),
        ),
      ),
      body: _buildBody(isTvOrWide),
      bottomNavigationBar: _showUpdateBanner
          ? SafeArea(
              child: Container(
                margin: const EdgeInsets.fromLTRB(12, 0, 12, 10),
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                decoration: BoxDecoration(
                  color: KiColors.appBarTeal,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: KiColors.goldBright, width: 1.8),
                  boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.45), blurRadius: 12, offset: const Offset(0, 4))],
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    const Text(
                      'UPDATE AVAILABLE!',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: KiColors.goldBright, fontSize: 15.5, fontWeight: FontWeight.w800, letterSpacing: 0.5),
                    ),
                    const SizedBox(height: 4),
                    const Text(
                      'A new version of this app is now ready.\nWhile using this version, would you like to update?',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: KiColors.goldSoft, fontSize: 14, height: 1.35),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        OutlinedButton(
                          style: OutlinedButton.styleFrom(
                            foregroundColor: KiColors.tealTextSoft,
                            side: const BorderSide(color: KiColors.goldAntique),
                            padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 10),
                          ),
                          onPressed: () => setState(() => _showUpdateBanner = false),
                          child: const Text('No', style: TextStyle(fontWeight: FontWeight.w600)),
                        ),
                        const SizedBox(width: 12),
                        ElevatedButton(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: KiColors.goldBright,
                            foregroundColor: KiColors.bgDeepTeal,
                            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 10),
                          ),
                          onPressed: _startBackgroundUpdate,
                          child: const Text('Yes', style: TextStyle(fontWeight: FontWeight.bold)),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            )
          : null,
    );
  }
  Widget _buildBody(bool isTvOrWide) {
    if (_loading) {
      return const Center(child: CircularProgressIndicator(color: KiColors.goldBright));
    }
    if (_error != null && _articles.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.wifi_off_rounded, color: KiColors.goldAntique, size: 48),
              const SizedBox(height: 14),
              Text(_error!, textAlign: TextAlign.center, style: const TextStyle(color: KiColors.goldSoft, fontSize: 17)),
              const SizedBox(height: 18),
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(backgroundColor: KiColors.goldBright, foregroundColor: KiColors.bgDeepTeal),
                onPressed: _fetchFeed,
                icon: const Icon(Icons.refresh),
                label: const Text('Try Again', style: TextStyle(fontWeight: FontWeight.bold)),
              ),
            ],
          ),
        ),
      );
    }
    final visibleArticles = _filteredArticles;
    if (visibleArticles.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            _selectedLanguage == 'all'
                ? 'No news articles published in the last 24 hours.\nTap Refresh icon at the top to check again.'
                : 'No $_selectedLanguageLabel news articles published in the last 24 hours.\nSwitch Filter News Language to All in the menu or tap Refresh.',
            textAlign: TextAlign.center,
            style: const TextStyle(color: KiColors.tealTextSoft, fontSize: 16, height: 1.5),
          ),
        ),
      );
    }
    return NewsSnippetCollection(
      articles: visibleArticles,
      isTvOrWide: isTvOrWide,
      onOpen: _openArticle,
      bookmarkedIds: _bookmarkedIds,
      onBookmark: _bookmarkArticle,
    );
  }
}

// === [15] SHARED NEWS SNIPPET LIST / TV GRID (Used by Home Screen & Bookmarks) ===
class NewsSnippetCollection extends StatelessWidget {
  final List<NewsArticle> articles;
  final bool isTvOrWide;
  final ValueChanged<NewsArticle> onOpen;
  final Set<String> pinnedIds;
  final ValueChanged<NewsArticle>? onTogglePin;
  final ValueChanged<NewsArticle>? onRemoveBookmark;
  final Set<String> bookmarkedIds;
  final ValueChanged<NewsArticle>? onBookmark;
  const NewsSnippetCollection({
    super.key,
    required this.articles,
    required this.isTvOrWide,
    required this.onOpen,
    this.pinnedIds = const {},
    this.onTogglePin,
    this.onRemoveBookmark,
    this.bookmarkedIds = const {},
    this.onBookmark,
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
    final isBookmarked = bookmarkedIds.contains(article.id);
    return TvFocusableCard(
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
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Flexible(
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(color: KiColors.bgDeepTeal, borderRadius: BorderRadius.circular(6), border: Border.all(color: KiColors.goldAntique, width: 1)),
                    child: Text(article.source, overflow: TextOverflow.ellipsis, style: TextStyle(color: KiColors.goldBright, fontSize: isTv ? 13.5 : 12.5, fontWeight: FontWeight.w600)),
                  ),
                ),
                if (onBookmark != null) ...[
                  const SizedBox(width: 8),
                  TextButton.icon(
                    style: TextButton.styleFrom(
                      foregroundColor: isBookmarked ? KiColors.bgDeepTeal : KiColors.goldBright,
                      backgroundColor: isBookmarked ? KiColors.goldBright : KiColors.bgDeepTeal,
                      padding: EdgeInsets.symmetric(horizontal: isTv ? 12 : 10, vertical: isTv ? 6 : 4),
                      minimumSize: Size.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18), side: const BorderSide(color: KiColors.goldAntique, width: 1.1)),
                    ),
                    onPressed: () => onBookmark!(article),
                    icon: Icon(isBookmarked ? Icons.bookmark_added_rounded : Icons.bookmark_add_rounded, size: isTv ? 17 : 15.5),
                    label: Text('Bookmark', style: TextStyle(fontSize: isTv ? 13.5 : 12.5, fontWeight: FontWeight.w700)),
                  ),
                ],
                if (onTogglePin != null) ...[
                  const SizedBox(width: 8),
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
            if (onRemoveBookmark != null) ...[
              const SizedBox(height: 12),
              Center(
                child: TextButton.icon(
                  style: TextButton.styleFrom(
                    foregroundColor: KiColors.goldBright,
                    backgroundColor: KiColors.bgDeepTeal,
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24), side: const BorderSide(color: KiColors.goldAntique, width: 1.2)),
                  ),
                  onPressed: () => onRemoveBookmark!(article),
                  icon: const Icon(Icons.bookmark_remove_rounded, size: 18),
                  label: Text('Remove from bookmark', style: TextStyle(fontSize: isTv ? 15 : 13.5, fontWeight: FontWeight.w700)),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

// === [16] BOOKMARKS SCREEN: Offline Reading List (Same Format as Home Screen) ===
class BookmarksScreen extends StatefulWidget {
  final List<NewsArticle> homeArticles;
  const BookmarksScreen({super.key, this.homeArticles = const []});
  @override
  State<BookmarksScreen> createState() => _BookmarksScreenState();
}
class _BookmarksScreenState extends State<BookmarksScreen> {
  List<BookmarkRecord> _bookmarks = [];
  bool _loading = true;
  @override
  void initState() {
    super.initState();
    _reload();
  }
  Future<void> _reload() async {
    final items = await BookmarkStore.loadAndPurgeExpired();
    if (mounted) {
      setState(() {
        _bookmarks = items;
        _loading = false;
      });
    }
  }
  Future<void> _openBookmarked(NewsArticle article) async {
    final idx = widget.homeArticles.indexWhere(
      (a) => a.id == article.id || (a.canonicalUrl.isNotEmpty && a.canonicalUrl == article.canonicalUrl),
    );
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ArticleReaderScreen(
          article: article,
          openedFromBookmarks: true,
          homeArticles: widget.homeArticles,
          currentIndex: idx,
        ),
      ),
    );
    await _reload();
  }
  Future<void> _toggleHeart(NewsArticle article) async {
    await BookmarkStore.togglePin(article.id);
    await _reload();
  }
  Future<void> _confirmRemoveBookmark(NewsArticle article) async {
    await BookmarkStore.removePermanently(article.id);
    await _reload();
  }

  @override
  Widget build(BuildContext context) {
    final isTvOrWide = MediaQuery.of(context).size.width >= 840;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Bookmarked', style: TextStyle(color: KiColors.goldBright, fontWeight: FontWeight.w700)),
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

// === [17] ARTICLE READER SCREEN: Top-Left Audio News, Top-Right Heart & Sticky Bottom Remove Tab ===
class ArticleReaderScreen extends StatefulWidget {
  final NewsArticle article;
  final bool openedFromBookmarks;
  final List<NewsArticle> homeArticles;
  final int currentIndex;
  const ArticleReaderScreen({
    super.key,
    required this.article,
    required this.openedFromBookmarks,
    this.homeArticles = const [],
    this.currentIndex = -1,
  });
  @override
  State<ArticleReaderScreen> createState() => _ArticleReaderScreenState();
}
class _ArticleReaderScreenState extends State<ArticleReaderScreen> {
  final FlutterTts _tts = FlutterTts();
  final ScrollController _scrollController = ScrollController();
  late NewsArticle _currentArticle;
  late int _currentIndex;
  bool _isBookmarked = false;
  bool _isPinned = false;
  bool _isSpeaking = false;
  bool _isPaused = false;
  int _pauseEpoch = 0;
  int _chunkBaseOffset = 0;
  int _chunkSpokenOffset = 0;
  bool _stopRequested = false;
  late String _resolvedGist;
  late String _resolvedFullText;
  @override
  void initState() {
    super.initState();
    _currentArticle = widget.article;
    _currentIndex = widget.currentIndex;
    _resolvedGist = _currentArticle.gist;
    _resolvedFullText = CustomPortalStore.cleanArticleBodyText(_currentArticle.fullText, headline: _currentArticle.headline, source: _currentArticle.source);
    _loadPinnedState();
    _ensureFullArticleBody();
    _initTts();
  }
  Future<void> _ensureFullArticleBody() async {
    final targetArticle = _currentArticle;
    final current = _resolvedFullText.trim();
    final needsFetch = current.length < 240 || current.toLowerCase() == targetArticle.headline.trim().toLowerCase();
    if (!needsFetch || targetArticle.canonicalUrl.isEmpty) return;
    final fetched = await CustomPortalStore.extractArticleBodyFromUrl(targetArticle.canonicalUrl);
    if (fetched.length > current.length && mounted && _currentArticle.id == targetArticle.id) {
      final isBn = RegExp(r'[\u0980-\u09FF]').hasMatch('${targetArticle.headline} $fetched');
      final newGist = CustomPortalStore.buildCleanGist(fetched, targetArticle.headline, isBn);
      final cleanedFetched = CustomPortalStore.cleanArticleBodyText(fetched, headline: targetArticle.headline, source: targetArticle.source);
      setState(() {
        _resolvedFullText = cleanedFetched;
        _resolvedGist = newGist;
      });
    }
  }
  Future<void> _loadPinnedState() async {
    final items = await BookmarkStore.loadAndPurgeExpired();
    final bookmarked = items.any((b) => b.article.id == _currentArticle.id);
    final pinned = items.any((b) => b.article.id == _currentArticle.id && b.isPinned);
    if (mounted) {
      setState(() {
        _isBookmarked = bookmarked;
        _isPinned = pinned;
      });
    }
  }
  Future<void> _setWakeLock(bool acquire) async {
    if (kIsWeb) return;
    try {
      await kWakeLockChannel.invokeMethod(acquire ? 'acquire' : 'release');
    } catch (_) {}
  }
  @override
  void dispose() {
    _stopRequested = true;
    _isPaused = false;
    unawaited(_setWakeLock(false));
    _tts.stop();
    _scrollController.dispose();
    super.dispose();
  }

  // === [18] AUDIO NEWS (TTS): Natural Indian Voices (bn-IN / en-IN), Active Filter & Chunked Playback ===
  String _detectVoiceGenderFromName(String rawName, {String label = ''}) {
    final text = '$rawName $label'.toLowerCase();
    const femaleTokens = [
      'female', '-f-', 'woman',
      // Bengali (bn-IN / bn-BD)
      'bn-in-language', 'bnf', 'bnx', 'bnc', 'ban',
      // English India (en-IN)
      'en-in-language', 'ind-f', 'ena', 'enc', 'ahp', 'ahq', 'heera', 'kalpana', 'veena', 'aditi', 'raveena', 'kajal', 'neerja',
      // English Australia (en-AU)
      'en-au-language', 'afa', 'afc', 'afh', 'aua', 'auc',
      // English UK (en-GB)
      'en-gb-language', 'fis', 'gba', 'gbc', 'gbg',
      // English US / Other (en-US / en-NG / etc.)
      'en-us-language', 'sfg', 'tpf', 'iob', 'iog', 'tpc', 'esd',
    ];
    const maleTokens = [
      'male', '-m-', 'man',
      // Bengali (bn-IN / bn-BD)
      'bn-bd-language', 'bin', 'bnm', 'bnd', 'bna',
      // English India (en-IN)
      'ind-m', 'end', 'ene', 'ahd', 'ahe', 'ravi', 'hemant', 'prabhat',
      // English Australia (en-AU)
      'afb', 'afd', 'aub', 'aud',
      // English UK (en-GB)
      'gbb', 'gbd', 'rjs',
      // English US / Other (en-US)
      'iol', 'iom', 'tpd', 'tpe', 'sfb',
    ];
    for (final tok in femaleTokens) {
      if (text.contains(tok)) return 'female';
    }
    for (final tok in maleTokens) {
      if (text.contains(tok)) return 'male';
    }
    return '';
  }
  String _detectVoiceGender(Map? voice) {
    if (voice == null) return '';
    return _detectVoiceGenderFromName((voice['name'] ?? '').toString(), label: (voice['label'] ?? '').toString());
  }
  Map<String, String> _pickVoiceForNextArticle(Map<String, String>? prevVoice, List<Map<String, String>> voices) {
    final prevName = (prevVoice?['name'] ?? '').trim();
    final prevLoc = (prevVoice?['locale'] ?? '').toLowerCase();
    final matchesLang = prevVoice != null &&
        ((_currentArticle.lang == 'bn' && prevLoc.startsWith('bn')) ||
            (_currentArticle.lang != 'bn' && prevLoc.startsWith('en')));
    if (matchesLang && prevName.isNotEmpty) {
      for (final v in voices) {
        if ((v['name'] ?? '').trim() == prevName) return v;
      }
    }
    if (matchesLang && prevVoice != null) return prevVoice;
    if (voices.isNotEmpty) {
      final prevGender = _detectVoiceGender(prevVoice);
      if (prevGender.isNotEmpty) {
        for (final v in voices) {
          if (_detectVoiceGender(v) == prevGender) return v;
        }
      }
      return voices.first;
    }
    return {'name': '', 'locale': _currentArticle.lang == 'bn' ? 'bn-IN' : 'en-IN'};
  }
  Future<void> _initTts() async {
    _tts.setProgressHandler((String text, int start, int end, String word) {
      if (!_isPaused && !_stopRequested) {
        _chunkSpokenOffset = _chunkBaseOffset + start;
      }
    });
    await _tts.awaitSpeakCompletion(true);
    await _tts.setVolume(1.0);
    await _tts.setSpeechRate(_currentArticle.lang == 'bn' ? 0.45 : 0.48);
  }
  int _voiceQualityScore(String name, String locale) {
    final lowName = name.toLowerCase();
    final lowLoc = locale.toLowerCase();
    var score = 0;
    if (lowLoc == 'bn-in' || lowLoc == 'bn_in' || lowLoc == 'en-in' || lowLoc == 'en_in') score += 50;
    if (lowName.contains('neural') || lowName.contains('wavenet') || lowName.contains('natural') || lowName.contains('sherpa') || lowName.contains('indic')) score += 40;
    if (lowName.contains('local')) score += 15;
    return score;
  }
  Future<List<Map<String, String>>> _refreshPlayableVoices() async {
    final targetLang = _currentArticle.lang == 'bn' ? 'bn' : 'en';
    final verified = <Map<String, String>>[];
    try {
      final rawVoices = await _tts.getVoices;
      if (rawVoices is List) {
        final checkedLocales = <String, bool>{};
        for (final item in rawVoices) {
          if (item is! Map) continue;
          final name = (item['name'] ?? '').toString().trim();
          final locale = (item['locale'] ?? '').toString().trim();
          final netReq = (item['network_required'] ?? '').toString().toLowerCase();
          if (name.isEmpty || locale.isEmpty || netReq == 'true' || netReq == '1') continue;
          final locLow = locale.toLowerCase();
          final isRelevant = (targetLang == 'bn')
              ? (locLow.startsWith('bn') || locLow.contains('bengali'))
              : (locLow.startsWith('en-in') || locLow.startsWith('en_in') || locLow.startsWith('en-gb') || locLow.startsWith('en'));
          if (!isRelevant) continue;
          final detectedGender = _detectVoiceGenderFromName(name);
          if (detectedGender != 'male' && detectedGender != 'female') continue;
          if (!checkedLocales.containsKey(locale)) {
            final avail = await _tts.isLanguageAvailable(locale);
            checkedLocales[locale] = (avail == true || avail == 1);
          }
          if (checkedLocales[locale] != true) continue;
          verified.add({
            'name': name,
            'locale': locale,
            'score': _voiceQualityScore(name, locale).toString(),
          });
        }
      }
    } catch (_) {}
    verified.sort((a, b) => (int.tryParse(b['score'] ?? '0') ?? 0).compareTo(int.tryParse(a['score'] ?? '0') ?? 0));
    var maleCount = 0;
    var femaleCount = 0;
    for (var i = 0; i < verified.length; i++) {
      final rawName = verified[i]['name'] ?? '';
      final detected = _detectVoiceGenderFromName(rawName);
      final genderIndex = detected == 'male' ? ++maleCount : ++femaleCount;
      verified[i]['label'] = _formatVoiceLabel(rawName, verified[i]['locale'] ?? '', genderIndex);
    }
    return verified;
  }
  String _formatLocaleVariant(String locale) {
    final parts = locale.trim().replaceAll('_', '-').split('-');
    final langCode = parts.isNotEmpty ? parts[0].toLowerCase() : '';
    final regionCode = parts.length > 1 ? parts[1].toUpperCase() : '';
    final langName = langCode == 'bn'
        ? 'Bengali'
        : (langCode == 'en' ? 'English' : langCode.toUpperCase());
    const regions = {
      'IN': 'India',
      'AU': 'Australia',
      'GB': 'UK',
      'UK': 'UK',
      'US': 'US',
      'CA': 'Canada',
      'IE': 'Ireland',
      'NZ': 'New Zealand',
      'SG': 'Singapore',
      'ZA': 'South Africa',
      'NG': 'Nigeria',
      'PH': 'Philippines',
      'KE': 'Kenya',
      'BD': 'Bangladesh',
    };
    final regionName = regions[regionCode] ?? regionCode;
    return regionName.isEmpty ? langName : '$langName $regionName';
  }
  String _formatVoiceLabel(String rawName, String locale, int index) {
    final detected = _detectVoiceGenderFromName(rawName);
    final genderPrefix = detected == 'female' ? 'Female ' : (detected == 'male' ? 'Male ' : '');
    final langVariant = _formatLocaleVariant(locale);
    return '${genderPrefix}Voice $index - $langVariant';
  }
  Future<void> _openAudioNewsPicker() async {
    if (_isSpeaking) {
      if (_isPaused) {
        if (mounted) setState(() => _isPaused = false);
        await _setWakeLock(true);
      } else {
        _pauseEpoch++;
        if (mounted) setState(() => _isPaused = true);
        await _tts.stop();
        await _setWakeLock(false);
      }
      return;
    }
    var voices = await _refreshPlayableVoices();
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: Row(
            children: [
              const SizedBox(width: 40),
              const Expanded(child: Text('Active Voices', textAlign: TextAlign.center, style: TextStyle(color: KiColors.goldBright, fontWeight: FontWeight.bold, fontSize: 18))),
              IconButton(
                tooltip: 'Refresh Playable Voices',
                icon: const Icon(Icons.refresh_rounded, color: KiColors.goldBright),
                onPressed: () async {
                  voices = await _refreshPlayableVoices();
                  setDialogState(() {});
                },
              ),
            ],
          ),
          actionsAlignment: MainAxisAlignment.center,
          content: SizedBox(
            width: 440,
            child: voices.isEmpty
                ? const Text(
                    'No installed voice pack found for this language on this device.\n\n1. Install free FOSS VoxSherpa-TTS (or download Bengali/Indian English voice data under Android Settings → Accessibility → Text-to-speech output).\n2. Tap the Refresh icon above.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: KiColors.tealTextSoft, fontSize: 15, height: 1.5),
                  )
                : ListView.separated(
                    shrinkWrap: true,
                    itemCount: voices.length,
                    separatorBuilder: (_, __) => const Divider(color: KiColors.borderTeal),
                    itemBuilder: (_, i) {
                      final v = voices[i];
                      return ListTile(
                        leading: const Icon(Icons.record_voice_over_rounded, color: KiColors.goldBright),
                        title: Text(v['label'] ?? v['name']!, style: const TextStyle(color: KiColors.goldSoft, fontWeight: FontWeight.w600, fontSize: 15)),
                        onTap: () async {
                          Navigator.of(ctx).pop();
                          await _speakArticleInChunks(v);
                        },
                      );
                    },
                  ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('Close', style: TextStyle(color: KiColors.tealTextSoft))),
          ],
        ),
      ),
    );
  }
  Future<void> _stopAudioPlayback() async {
    _stopRequested = true;
    _isPaused = false;
    _chunkBaseOffset = 0;
    _chunkSpokenOffset = 0;
    await _tts.stop();
    await _setWakeLock(false);
    if (mounted) {
      setState(() {
        _isSpeaking = false;
        _isPaused = false;
      });
    }
  }
  List<String> _splitIntoSpeakableChunks(String text) {
    final sentences = text.split(RegExp(r'(?<=[।.!?])\s+|\n+'));
    final chunks = <String>[];
    for (final s in sentences) {
      final clean = s.trim();
      if (clean.isEmpty) continue;
      chunks.add(clean);
    }
    return chunks;
  }
  Future<void> _speakArticleInChunks(Map<String, String> initialVoice) async {
    _stopRequested = false;
    _isPaused = false;
    _chunkBaseOffset = 0;
    _chunkSpokenOffset = 0;
    await _tts.stop();
    await _setWakeLock(true);
    if (mounted) {
      setState(() {
        _isSpeaking = true;
        _isPaused = false;
      });
    }
    var activeVoice = initialVoice;
    try {
      while (mounted && !_stopRequested) {
        final locale = activeVoice['locale'] ?? (_currentArticle.lang == 'bn' ? 'bn-IN' : 'en-IN');
        await _tts.setLanguage(locale);
        if ((activeVoice['name'] ?? '').isNotEmpty) {
          await _tts.setVoice({'name': activeVoice['name']!, 'locale': locale});
        }
        await _tts.setSpeechRate(_currentArticle.lang == 'bn' ? 0.45 : 0.48);
        await _tts.setPitch(1.0);
        final chunks = _splitIntoSpeakableChunks('${_currentArticle.headline}। $_resolvedFullText');
        var completedAll = true;
        var chunkIdx = 0;
        var resumeOffset = 0;
        while (chunkIdx < chunks.length) {
          if (_stopRequested || !mounted) {
            completedAll = false;
            break;
          }
          if (_isPaused) {
            await Future<void>.delayed(const Duration(milliseconds: 200));
            continue;
          }
          final fullChunk = chunks[chunkIdx];
          final safeOffset = (resumeOffset >= 0 && resumeOffset < fullChunk.length) ? resumeOffset : 0;
          final textToSpeak = fullChunk.substring(safeOffset).trimLeft();
          if (textToSpeak.isEmpty) {
            resumeOffset = 0;
            chunkIdx++;
            continue;
          }
          _chunkBaseOffset = fullChunk.length - textToSpeak.length;
          _chunkSpokenOffset = _chunkBaseOffset;
          final epoch = _pauseEpoch;
          final result = await _tts.speak(textToSpeak);
          if (_stopRequested || !mounted) {
            completedAll = false;
            break;
          }
          if (_isPaused || _pauseEpoch != epoch) {
            resumeOffset = _chunkSpokenOffset;
            continue;
          }
          if (result != 1 && !kIsWeb) {
            completedAll = false;
            break;
          }
          resumeOffset = 0;
          _chunkBaseOffset = 0;
          _chunkSpokenOffset = 0;
          chunkIdx++;
        }
        if (!completedAll || _stopRequested || !mounted) break;
        final int nextIndex;
        if (_currentIndex < 0) {
          if (widget.homeArticles.isEmpty) break;
          nextIndex = widget.homeArticles.length - 1;
        } else {
          nextIndex = _currentIndex - 1;
          if (nextIndex < 0 || nextIndex >= widget.homeArticles.length) break;
        }
        var remainingWaitMs = 5000;
        var lastTick = DateTime.now();
        while (remainingWaitMs > 0) {
          if (_stopRequested || !mounted) break;
          if (_isPaused) {
            await Future<void>.delayed(const Duration(milliseconds: 200));
            lastTick = DateTime.now();
            continue;
          }
          await Future<void>.delayed(const Duration(milliseconds: 250));
          final now = DateTime.now();
          remainingWaitMs -= now.difference(lastTick).inMilliseconds;
          lastTick = now;
        }
        if (_stopRequested || !mounted) break;
        final nextArticle = widget.homeArticles[nextIndex];
        setState(() {
          _currentArticle = nextArticle;
          _currentIndex = nextIndex;
          _resolvedGist = nextArticle.gist;
          _resolvedFullText = CustomPortalStore.cleanArticleBodyText(nextArticle.fullText, headline: nextArticle.headline, source: nextArticle.source);
        });
        if (_scrollController.hasClients) {
          _scrollController.jumpTo(0);
        }
        unawaited(_loadPinnedState());
        await _ensureFullArticleBody();
        if (_stopRequested || !mounted) break;
        final nextVoices = await _refreshPlayableVoices();
        if (_stopRequested || !mounted) break;
        activeVoice = _pickVoiceForNextArticle(activeVoice, nextVoices);
      }
    } finally {
      await _setWakeLock(false);
      if (mounted) {
        setState(() {
          _isSpeaking = false;
          _isPaused = false;
        });
      }
    }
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

  // === [20] ARTICLE READER LAYOUT: Top-Right Heart, Scrollable Article & Floating Bottom Remove Tab ===
  Future<void> _toggleHeart() async {
    final next = await BookmarkStore.togglePin(_currentArticle.id, article: _currentArticle);
    if (mounted) {
      setState(() {
        _isPinned = next;
        if (next) _isBookmarked = true;
      });
    }
  }
  Future<void> _bookmarkCurrentArticle() async {
    await BookmarkStore.saveBookmark(_currentArticle);
    if (mounted) setState(() => _isBookmarked = true);
  }
  Future<void> _confirmRemoveBookmark() async {
    await BookmarkStore.removePermanently(_currentArticle.id);
    if (!mounted) return;
    if (widget.openedFromBookmarks) {
      _stopRequested = true;
      unawaited(_setWakeLock(false));
      await _tts.stop();
      if (!mounted) return;
      Navigator.of(context).popUntil((route) => route.isFirst);
    } else {
      setState(() {
        _isBookmarked = false;
        _isPinned = false;
      });
    }
  }
  @override
  Widget build(BuildContext context) {
    final isTvOrWide = MediaQuery.of(context).size.width >= 840;
    final dateTimeLine = _formatArticleDateTime(_currentArticle.publishedAt);
    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: false,
        titleSpacing: 8,
        title: Row(
          children: [
            IconButton(tooltip: 'Back', icon: const Icon(Icons.arrow_back_rounded, color: KiColors.tealTextSoft), onPressed: () => Navigator.of(context).pop()),
            if (!_isSpeaking)
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: KiColors.goldBright,
                  foregroundColor: KiColors.bgDeepTeal,
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
                ),
                onPressed: _openAudioNewsPicker,
                icon: const Icon(Icons.volume_up_rounded, size: 20),
                label: const Text('Read News For Me', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14.5)),
              )
            else
              Expanded(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: KiColors.goldAntique,
                          foregroundColor: KiColors.bgDeepTeal,
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                          minimumSize: Size.zero,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
                        ),
                        onPressed: _openAudioNewsPicker,
                        icon: Icon(_isPaused ? Icons.play_circle_rounded : Icons.pause_circle_rounded, size: 18),
                        label: Text(_isPaused ? 'Resume Audio' : 'Pause Audio', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5)),
                      ),
                      const SizedBox(width: 8),
                      ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: KiColors.goldBright,
                          foregroundColor: KiColors.bgDeepTeal,
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                          minimumSize: Size.zero,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
                        ),
                        onPressed: _stopAudioPlayback,
                        icon: const Icon(Icons.stop_circle_rounded, size: 18),
                        label: const Text('Stop Audio', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5)),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: _isPinned ? 'Pinned forever in Bookmark' : 'Pin forever in Bookmark',
            icon: Icon(_isPinned ? Icons.favorite_rounded : Icons.favorite_border_rounded, color: KiColors.goldBright, size: 28),
            onPressed: _toggleHeart,
          ),
          const SizedBox(width: 8),
        ],
        bottom: PreferredSize(preferredSize: const Size.fromHeight(1.5), child: Container(height: 1.5, color: KiColors.goldAntique.withValues(alpha: 0.6))),
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 820),
            child: SingleChildScrollView(
              controller: _scrollController,
              padding: EdgeInsets.symmetric(horizontal: isTvOrWide ? 40 : 18, vertical: isTvOrWide ? 24 : 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(color: KiColors.surfaceTeal, borderRadius: BorderRadius.circular(6), border: Border.all(color: KiColors.goldAntique)),
                    child: Text(_currentArticle.source, style: TextStyle(color: KiColors.goldBright, fontSize: isTvOrWide ? 15 : 13.5, fontWeight: FontWeight.w600)),
                  ),
                  const SizedBox(height: 14),
                  Text(_currentArticle.headline, style: TextStyle(color: KiColors.goldSoft, fontSize: isTvOrWide ? 30 : 23, fontWeight: FontWeight.w700, height: 1.3)),
                  const SizedBox(height: 16),
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(color: KiColors.surfaceTeal, borderRadius: BorderRadius.circular(10), border: const Border(left: BorderSide(color: KiColors.goldBright, width: 3.5))),
                    child: Text(_resolvedGist, style: TextStyle(color: KiColors.tealTextSoft, fontSize: isTvOrWide ? 19 : 16, fontStyle: FontStyle.italic, height: 1.55)),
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
                          text: _resolvedFullText,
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
      bottomNavigationBar: SafeArea(
        child: Container(
          margin: const EdgeInsets.fromLTRB(16, 4, 16, 10),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(
            color: KiColors.appBarTeal,
            borderRadius: BorderRadius.circular(30),
            border: Border.all(color: KiColors.goldBright, width: 1.5),
            boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.4), blurRadius: 10, offset: const Offset(0, 3))],
          ),
          child: Center(
            heightFactor: 1.0,
            child: TextButton.icon(
              style: TextButton.styleFrom(foregroundColor: KiColors.goldBright, padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 8)),
              onPressed: _isBookmarked ? _confirmRemoveBookmark : _bookmarkCurrentArticle,
              icon: Icon(_isBookmarked ? Icons.bookmark_remove_rounded : Icons.bookmark_add_rounded, size: 21),
              label: Text(_isBookmarked ? 'Remove from bookmark' : 'Bookmark', style: TextStyle(fontSize: isTvOrWide ? 17 : 15, fontWeight: FontWeight.w700)),
            ),
          ),
        ),
      ),
    );
  }
}
