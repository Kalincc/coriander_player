import 'dart:isolate';
import 'dart:math';

import 'package:coriander_player/library/artist_name_normalizer.dart';
import 'package:coriander_player/library/audio_library.dart';
import 'package:coriander_player/library/audio_path_key.dart';
import 'package:coriander_player/library/fm_learning.dart';
import 'package:coriander_player/library/fm_sound.dart';
import 'package:coriander_player/library/playback_history_models.dart';
import 'package:coriander_player/library/playlist.dart';

class FmPick {
  const FmPick(this.audio, this.reason, this.features);
  final Audio audio;
  final String reason;
  final List<double> features;

  FmPick rebind(Audio audio) => FmPick(audio, reason, features);
}

// Only send metadata to the worker. Resolve results against the live library
// so that we never put copied Audio objects into the playback queue.
Future<List<FmPick>> loadPrivateFm({
  required List<PlaybackHistoryEvent> history,
  String? soundDirectory,
  FmSoundMode soundMode = FmSoundMode.off,
  required int exploration,
  List<FmSample> feedback = const [],
  List<String> tail = const [],
  List<String> upcoming = const [],
  List<String> previous = const [],
}) async {
  final library = AudioLibrary.instance;
  final songs = library.audioCollection;
  if (songs.isEmpty) return [];
  final liked = PLAYLISTS
      .where((p) => p.name == likedPlaylistName)
      .expand((p) => p.audios.keys)
      .toList();
  final aliases = artistNameOverrides;
  final online = artistOnlineAliases;
  final result = await Isolate.run(() {
    artistNameOverrides = aliases;
    artistOnlineAliases = online;
    Map<String, FmVector> vectors = const {};
    if (soundMode != FmSoundMode.off && soundDirectory != null) {
      try {
        vectors = readFmIndex(soundDirectory, songs);
      } catch (_) {
        // The optional index must never prevent normal FM continuation.
      }
    }
    return rankPrivateFm(songs, history,
        soundMode: soundMode,
        vectors: vectors,
        feedback: feedback,
        exploration: exploration,
        now: DateTime.now(),
        liked: liked,
        tail: tail,
        upcoming: upcoming,
        previous: previous);
  });
  final current = AudioLibrary.instance;
  return [
    for (final pick in result)
      if (current.audioForPath(pick.audio.path) case final audio?)
        pick.rebind(audio)
  ];
}

class _Track {
  _Track(this.audio)
      : artists = audio.splitedArtists
            .map(normalizeArtistName)
            .where((a) => a.isNotEmpty)
            .map(artistNameKey)
            .toSet(),
        album = audio.album.trim().isEmpty
            ? ''
            : '${audio.effectiveAlbumArtist.trim().toLowerCase()}\u0000${audio.album.trim().toLowerCase()}';
  final Audio audio;
  final Set<String> artists;
  final String album;
  int plays = 0;
  int days = 0;
  double weight = 0;
  double affinity = 0;
  double timed = 0;
  double feedback = 0;
  FmVector? vector;
  double anchorFit = 0;
  late List<double> features;
  double score = 0;
  bool discovery = false;
  String reason = '';
}

// Each listening session is a set of songs. Cosine similarity gives shorter,
// focused sessions more weight than a long day of background playback.
void _neighbors(List<Set<_Track>> sessions, List<_Track> context) {
  if (context.isEmpty) return;
  final query = context.toSet();
  final matches = <({Set<_Track> songs, double similarity})>[];
  for (final songs in sessions) {
    final common = query.where(songs.contains).length;
    if (common == 0) continue;
    matches.add(
        (songs: songs, similarity: common / sqrt(songs.length * query.length)));
  }
  matches.sort((a, b) => b.similarity.compareTo(a.similarity));
  for (final match in matches.take(20)) {
    for (final track in match.songs) {
      if (!query.contains(track)) track.affinity += match.similarity;
    }
  }
}

List<FmPick> rankPrivateFm(
    List<Audio> songs, List<PlaybackHistoryEvent> history,
    {required DateTime now,
    required int exploration,
    FmSoundMode soundMode = FmSoundMode.off,
    Map<String, FmVector> vectors = const {},
    List<FmSample> feedback = const [],
    List<String> liked = const [],
    List<String> tail = const [],
    List<String> upcoming = const [],
    List<String> previous = const [],
    Random? random,
    int limit = 20}) {
  final rng = random ?? Random();
  final explore = exploration.clamp(0, 100) / 100;
  final byPath = <String, _Track>{};
  for (final song in songs) {
    byPath.putIfAbsent(audioPathKey(song.path), () => _Track(song));
  }
  if (byPath.isEmpty || limit <= 0) return [];
  final resolved = <String, _Track?>{};
  _Track? resolve(String path) =>
      resolved.putIfAbsent(path, () => byPath[audioPathKey(path)]);
  final favorites = liked.map(resolve).whereType<_Track>().toSet();
  final shown = previous.map(resolve).whereType<_Track>().toSet();
  final events = history
      .where((e) => e.qualified && !e.startedAt.isAfter(now))
      .toList()
    ..sort((a, b) => a.startedAt.compareTo(b.startedAt));
  final sessions = <Set<_Track>>[];
  final listened = <_Track>[];
  final artistWeights = <String, double>{};
  final timedArtists = <String, double>{};
  DateTime? lastEnd;
  int sessionStart = 0;
  for (final event in events) {
    final track = resolve(event.path);
    if (track == null) continue;
    if (lastEnd == null ||
        event.startedAt.difference(lastEnd).inMinutes >= 30) {
      sessions.add({});
      sessionStart = listened.length;
    }
    lastEnd = event.startedAt.add(event.listened);
    sessions.last.add(track);
    listened.add(track);
    track.plays++;
    track.days = now.difference(event.startedAt).inDays;
    final weight = pow(0.5, track.days / 30).toDouble();
    final timed = weight * fmTimeMatch(event.startedAt, now);
    track.timed += timed;
    track.weight += weight;
    for (final name in track.artists) {
      artistWeights[name] = (artistWeights[name] ?? 0) + weight;
      timedArtists[name] = (timedArtists[name] ?? 0) + timed;
    }
  }
  final queued = tail.map(resolve).whereType<_Track>().toList();
  final context = <_Track>[];
  if (lastEnd != null && now.difference(lastEnd).inMinutes < 30) {
    context.addAll(listened.skip(sessionStart));
    sessions.removeLast();
  }
  context.addAll(queued);
  _neighbors(sessions, context.reversed.take(5).toList());
  // Unplayed items affect spacing across the batch boundary, never taste.
  final recent = [
    ...listened.reversed.take(30).where((t) => t.days < 7).toList().reversed,
    ...queued,
    ...upcoming.map(resolve).whereType<_Track>(),
  ];
  final cooling = recent.reversed.take(min(30, byPath.length ~/ 2)).toSet();

  final usable = feedback
      .where((s) => !s.time.isAfter(now) && byPath.containsKey(s.key))
      .toList();
  final bandit = usable.isEmpty ? null : FmBandit(usable, now);
  final artistFeedback = <String, double>{};
  for (final sample in usable) {
    final track = byPath[sample.key]!;
    final value = sample.signal.reward / 5 * fmDecay(sample, now);
    track.feedback += value;
    for (final name in track.artists) {
      artistFeedback[name] = (artistFeedback[name] ?? 0) +
          value * (.25 + .75 * fmTimeMatch(sample.time, now));
    }
  }
  final useSound = soundMode != FmSoundMode.off && vectors.isNotEmpty;
  if (useSound) {
    for (final t in byPath.values) {
      t.vector = vectors[t.audio.path];
    }
  }
  final anchor = useSound
      ? queued.reversed
          .followedBy(listened.reversed)
          .followedBy(favorites)
          .where((t) => t.vector != null && t.feedback >= 0)
          .firstOrNull
      : null;
  final roam = soundMode == FmSoundMode.roam;
  for (final t in byPath.values) {
    if (anchor != null && t.vector != null) {
      t.anchorFit = _soundFit(t.vector!, anchor.vector!);
    }
    final artist = t.artists.fold(0.0, (v, a) => max(v, artistWeights[a] ?? 0));
    final byHour = t.artists.fold(0.0, (v, a) => max(v, timedArtists[a] ?? 0));
    final preference =
        t.artists.fold(0.0, (v, a) => v + (artistFeedback[a] ?? 0)) /
            max(1, t.artists.length);
    // One play at a particular hour is not evidence of a routine.
    final timeFit = .55 * max(0.0, t.timed - 1) / (1 + t.weight) +
        .45 * max(0.0, byHour - 1) / (2 + artist);
    final forgotten = t.plays >= 2 && t.days >= 30;
    t.discovery = t.plays == 0 && !favorites.contains(t);
    // Provide a floor for forgotten repeats instead of stacking an old-song
    // bonus on top of frequent plays and crowding out current favorites.
    final familiar = (favorites.contains(t) ? 0.65 : 0.0) +
        max(t.weight / (1 + t.weight), forgotten ? 0.65 : 0.0) +
        0.5 * artist / (3 + artist);
    final session = t.affinity / (1 + t.affinity);
    t.features = fmFeatures(
        liked: favorites.contains(t),
        frequency: t.weight / (1 + t.weight),
        artist: artist / (3 + artist),
        forgotten: forgotten,
        session: session,
        discovery: t.discovery,
        timeFit: timeFit);
    final learned = bandit?.score(t.features) ?? 0;
    t.score = (1 - 0.6 * explore) * familiar +
        (roam ? .55 : 1.25) * t.anchorFit +
        1.6 * session +
        .65 * timeFit +
        .45 * learned +
        .4 * preference.clamp(-1.0, 1.0) +
        t.feedback.clamp(-2.0, .8) +
        (0.18 + 0.45 * explore) * rng.nextDouble();
    // Soft exclusions allow small libraries to keep playing.
    if (cooling.contains(t)) t.score -= 7;
    if (shown.contains(t)) t.score -= 5;
    if (t == recent.lastOrNull) t.score -= 15;
    t.reason = switch (t) {
      _ when t.feedback > .7 => '你在 FM 里多次听完或喜欢过这首歌',
      _ when preference > .65 => '你在 FM 里常听或喜欢这位歌手',
      _ when t.timed >= 1.5 => '你常在这个时段听这首歌',
      _ when byHour >= 2 && timeFit > .18 => '你常在这个时段听这位歌手',
      _ when forgotten => '听过 ${t.plays} 次，已有 ${t.days} 天没听',
      _ when t.affinity > 0 => '曾和最近听的歌一起播放',
      _ when favorites.contains(t) => '来自「我喜欢」',
      _ when t.plays == 0 && artist > 0 => '听过这位歌手，试试这首',
      _ when t.plays == 0 => '近一年没有收听记录',
      _ when t.plays > 1 => '近一年听过 ${t.plays} 次',
      _ when t.days > 0 => '上次听是在 ${t.days} 天前',
      _ => '今天听过，再听一次',
    };
  }
  // Retrieve separately so thousands of familiar tracks cannot crowd all
  // discoveries out of the bounded MMR pass (or vice versa).
  final shortlist = <_Track>[];
  for (final discovery in [false, true]) {
    final pool = byPath.values.where((t) => t.discovery == discovery).toList()
      ..sort((a, b) => b.score.compareTo(a.score));
    final top = pool.take(max(100, limit));
    shortlist.addAll(top);
    final seen = top.expand((t) => t.artists).toSet();
    final cap = shortlist.length + 100;
    for (final t in pool.skip(top.length)) {
      if (shortlist.length >= cap) break;
      if (t.artists.every(seen.contains)) continue;
      seen.addAll(t.artists);
      shortlist.add(t);
    }
  }
  final result = <FmPick>[];
  _Track? lastSound = anchor;
  var discoveries = 0;
  while (result.length < limit && shortlist.isNotEmpty) {
    final wantDiscovery = (result.length + 1) * explore - discoveries > 0.5;
    var best = double.negativeInfinity;
    var bestFit = 0.0;
    var index = 0;
    for (var i = 0; i < shortlist.length; i++) {
      final t = shortlist[i];
      double similarity = 0;
      for (final other in recent.reversed.take(4)) {
        if (t.album.isNotEmpty && t.album == other.album) similarity = 1;
      }
      for (final other in recent.reversed.take(2)) {
        if (t.artists.any(other.artists.contains)) {
          similarity = max(similarity, 0.8);
        }
      }
      // Space discoveries through the batch. Cooldown and refresh penalties
      // still outweigh this preference when a pool runs out of fresh tracks.
      final bonus = t.discovery == wantDiscovery ? 3.5 : 0.0;
      final fit = useSound && lastSound != null && t.vector != null
          ? (lastSound == anchor
              ? t.anchorFit
              : _soundFit(t.vector!, lastSound.vector!))
          : 0.0;
      // In roaming mode the previous selection gradually replaces the seed.
      final drift = roam ? result.length / max(1, limit - 1) : 0.0;
      final transition = roam
          ? (1 + .55 * drift) * fit - .55 * drift * t.anchorFit
          : (anchor == null ? fit : 0.0);
      final score = t.score + bonus - 1.5 * similarity + transition;
      if (score > best) {
        best = score;
        index = i;
        bestFit = fit;
      }
    }
    final next = shortlist.removeAt(index);
    if (next.discovery) discoveries++;
    final reason = bestFit >= .42 && lastSound != null && lastSound != next
        ? '与《${lastSound.audio.title}》听感相近'
        : next.reason;
    result.add(FmPick(next.audio, reason, next.features));
    if ((roam || lastSound == null) && next.vector != null) lastSound = next;
    recent.add(next);
  }
  return result;
}

double _soundFit(FmVector a, FmVector b) =>
    ((a.cosine(b) - .4) / .6).clamp(0.0, 1.0);
