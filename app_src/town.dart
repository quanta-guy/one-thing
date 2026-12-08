import 'dart:async';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'civ.dart';
import 'island.dart';

const ink = Color(0xFF17130A), yellow = Color(0xFFFFD60A);
const _mapSize = Size(1664, 1060), _origin = Offset(832, 90);

Color rarityColor(String rarity) => switch (rarity) {
  'Rare' => yellow, 'Epic' => const Color(0xFFB57BFF), _ => const Color(0xFFC9D1CC),
};

class TreasureImage extends StatelessWidget {
  const TreasureImage(this.id, {super.key});
  final String id;
  @override
  Widget build(BuildContext context) => Image.asset('assets/treasures/$id.png', fit: BoxFit.contain,
      excludeFromSemantics: true, errorBuilder: (_, _, _) => Icon(
          id.contains('chest') || id.startsWith('gold') ? Icons.inventory_2_outlined : Icons.auto_awesome,
          size: 48, color: yellow));
}

class UpgradeImage extends StatelessWidget {
  const UpgradeImage(this.sprite, {super.key});
  final String sprite;
  @override
  Widget build(BuildContext context) => Image.asset('assets/upgrades/$sprite.png', fit: BoxFit.contain,
      excludeFromSemantics: true, errorBuilder: (_, _, _) => Icon(sprite == 'tools_3' ? Icons.star : Icons.handyman_outlined, color: yellow));
}

Offset project(num x, num y) => _origin + Offset(32.0 * (x - y), 16.0 * (x + y) - 28);
Offset cellCenter(Cell c) => project(c.$1 + 0.5, c.$2 + 0.5);
Cell cellAt(Offset p) {
  final d = p - _origin + const Offset(0, 28);
  return ((d.dx / 64 + d.dy / 32).floor(), (d.dy / 32 - d.dx / 64).floor());
}

/// Also used by focus, results and the building strip.
class BuildingImage extends StatelessWidget {
  const BuildingImage(this.age, this.index, this.stage, {super.key});
  final int age, index;
  final double stage;
  @override
  Widget build(BuildContext context) {
    final image = Image.asset('assets/world/${ages[age].id}_$index.png',
        fit: BoxFit.contain, alignment: Alignment.bottomCenter, gaplessPlayback: true, excludeFromSemantics: true,
        errorBuilder: (_, _, _) => const SizedBox.shrink());
    if (stage >= 1) return image;
    return Stack(fit: StackFit.expand, children: [
      ColorFiltered(colorFilter: const ColorFilter.mode(Color(0x77FFFFFF), BlendMode.srcIn), child: image),
      ClipRect(clipper: _Rise(stage), child: image),
    ]);
  }
}

class _Rise extends CustomClipper<Rect> {
  const _Rise(this.stage);
  final double stage;
  @override
  Rect getClip(Size size) => Rect.fromLTRB(0, size.height * (1 - (stage * 12).floor() / 12), size.width, size.height);
  @override
  bool shouldReclip(_Rise oldClipper) => oldClipper.stage != stage;
}

class WorldView extends StatefulWidget {
  const WorldView({super.key, required this.world, required this.units, required this.places, required this.residents,
    required this.hour, this.buildMode = false, this.selected, this.focusRequest = 0, this.onSelect, this.onMove, this.snapshotKey,
    this.bottomInset = 250, this.treasures = const {}, this.upgrades = const {}, this.upgradePlaces = const {},
    this.trouble, this.character, this.fireworks = false, this.onSite, this.greeting});
  final World world;
  final int units, residents, focusRequest;
  final Map<int, Cell> places;
  final Map<int, Cell> treasures;
  final Map<String, int> upgrades;
  final Map<int, Cell> upgradePlaces;
  final int? trouble;
  final String? character;
  final String? greeting;
  final bool fireworks;
  final VoidCallback? onSite;
  final double hour, bottomInset;
  final bool buildMode;
  final int? selected;
  final ValueChanged<int>? onSelect;
  final bool Function(int, Cell)? onMove;
  final GlobalKey? snapshotKey;
  @override
  State<WorldView> createState() => _WorldViewState();
}

class _WorldViewState extends State<WorldView> with SingleTickerProviderStateMixin {
  final _time = ValueNotifier(0.0); // seconds
  Timer? _beat;
  late final _glide = AnimationController(vsync: this, duration: const Duration(milliseconds: 650))..addListener(_gliding);
  final _camera = TransformationController();
  final _images = <String, ui.Image>{};
  final _hits = <({Rect rect, int id})>[];
  Set<Cell> _land = {}, _roads = {};
  Map<int, Cell> _places = {};
  List<List<Cell>> _paths = [];
  ui.Picture? _terrain;
  Matrix4? _from, _to;
  Size _viewport = Size.zero;
  int _age = -1, _light = -1;
  String? _character;
  bool _still = true, _ready = false;
  String? _words;
  Cell? _attempt;
  bool _valid = true;
  Timer? _hush, _reject;

  @override
  void initState() {
    super.initState();
    unawaited(_loadSprites());
  }

  Future<void> _loadSprites() async {
    final paths = [
      for (final a in ages) for (var i = 0; i < 4; i++) 'assets/world/${a.id}_$i.png',
      for (final a in ages) for (final id in a.residents) 'assets/robots/$id.png',
      for (var i = 0; i < 4; i++) 'assets/nature/$i.png',
      for (final t in treasures) 'assets/treasures/${t.id}.png',
      for (final u in villageUpgrades) 'assets/upgrades/${u.sprite}.png',
      for (var i = 0; i < 4; i++) 'assets/upgrades/trouble_$i.png',
    ];
    await Future.wait(paths.map((path) async {
      ui.Codec? codec;
      try {
        final bytes = await rootBundle.load(path);
        codec = await ui.instantiateImageCodec(bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes));
        final frame = await codec.getNextFrame();
        if (mounted) {
          setState(() => _images[path] = frame.image);
        } else {
          frame.image.dispose();
        }
      } catch (_) {
        // Missing art must never stop tasks or the map from working.
      } finally {
        codec?.dispose();
      }
    }));
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _still = MediaQuery.disableAnimationsOf(context);
    // 30 frames a second suit a block world; a ticker would redraw at the screen's 120 and drain the battery
    _beat?.cancel();
    _beat = _still || !TickerMode.valuesOf(context).enabled
        ? null
        : Timer.periodic(const Duration(milliseconds: 33), (_) {
            final here = WidgetsBinding.instance.lifecycleState;
            if (here == null || here == AppLifecycleState.resumed) _time.value += 0.033;
          });
    if (_still) {
      _glide.stop();
      if (_to != null) _camera.value = _to!;
    }
    _prepare();
  }

  @override
  void didUpdateWidget(WorldView oldWidget) {
    super.didUpdateWidget(oldWidget);
    _prepare();
    final started = oldWidget.world.siteBuilding != widget.world.siteBuilding || oldWidget.world.finished != widget.world.finished;
    if (started || oldWidget.selected != widget.selected || oldWidget.focusRequest != widget.focusRequest) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _focus(widget.selected ?? _landmark);
      });
    }
    if (!widget.buildMode) { _attempt = null; _reject?.cancel(); }
  }

  void _prepare() {
    final ground = land(widget.units, widget.places);
    final visible = {for (final e in widget.places.entries)
      if (widget.world.built.contains(e.key) || e.key == widget.world.siteBuilding) e.key: e.value};
    var terrainChanged = !setEquals(ground, _land);
    final changed = terrainChanged || !mapEquals(visible, _places);
    if (changed) {
      _land = ground;
      _places = visible;
      final paths = roads(_places, _land);
      terrainChanged = terrainChanged || !setEquals(paths, _roads);
      _roads = paths;
      final ends = _places.keys.toList()..sort();
      final cells = _roads.toList()..sort((a, b) => a.$1 != b.$1 ? a.$1.compareTo(b.$1) : a.$2.compareTo(b.$2));
      _paths = [
        for (var i = 0; i < 12; i++)
          if (ends.length >= 2)
            route(_roads, front(_places[ends[i % ends.length]]!), front(_places[ends[(i + 1) % ends.length]]!))
          else if (cells.isNotEmpty) route(_roads, cells.first, cells.last),
      ];
    }
    final light = widget.hour < 5.5 || widget.hour >= 19.5 ? 2 : (widget.hour < 7 || widget.hour >= 17.5 ? 1 : 0);
    if (_terrain != null && !terrainChanged && _age == widget.world.age && _light == light && _character == widget.character) return;
    _age = widget.world.age;
    _light = light;
    _character = widget.character;
    final recorder = ui.PictureRecorder();
    _drawTerrain(Canvas(recorder), _land, _roads, _age, _light, _character);
    _terrain?.dispose();
    _terrain = recorder.endRecording();
  }

  void _gliding() {
    if (_from != null && _to != null) {
      _camera.value = Matrix4Tween(begin: _from, end: _to).transform(Curves.easeInOut.transform(_glide.value));
    }
  }

  void _focus(int building, {bool initial = false}) {
    final at = (building >= 52 ? widget.upgradePlaces[building - 52] : building >= 28 ? widget.treasures[building - 28] : _places[building]) ?? (12, 12);
    if (_viewport.isEmpty) return;
    var p = (building >= 28 ? cellCenter(at) : project(at.$1 + 1, at.$2 + 1)) - const Offset(0, 32);
    final available = max(120.0, _viewport.height - widget.bottomInset - 110);
    var zoom = _camera.value.getMaxScaleOnAxis();
    if (initial) {
      final points = _land.map(cellCenter).toList();
      final width = points.map((p) => p.dx).reduce(max) - points.map((p) => p.dx).reduce(min) + 100;
      final height = points.map((p) => p.dy).reduce(max) - points.map((p) => p.dy).reduce(min) + 160;
      final fit = min(_viewport.width / width, available / height);
      zoom = fit.clamp(0.6, 1.3).toDouble();
      // While the whole island fits, centre the island rather than the building
      if (fit >= 0.6) {
        p = Offset((points.map((p) => p.dx).reduce(max) + points.map((p) => p.dx).reduce(min)) / 2,
            (points.map((p) => p.dy).reduce(max) + points.map((p) => p.dy).reduce(min)) / 2 - 20);
      }
    }
    _glide.stop();
    _from = _camera.value.clone();
    _to = Matrix4.identity()
      ..setEntry(0, 0, zoom)..setEntry(1, 1, zoom)
      ..setTranslationRaw(_viewport.width / 2 - p.dx * zoom, 110 + available / 2 - p.dy * zoom, 0);
    if (_still || initial) { _camera.value = _to!; } else { _glide.forward(from: 0); }
  }

  int get _landmark => widget.world.site?.building == null && widget.world.site != null
      ? 52 + villageUpgrades.indexWhere((u) => u.id == widget.world.site!.id) : widget.world.landmark;

  void _say(String what) {
    unawaited(HapticFeedback.selectionClick());
    _hush?.cancel();
    _hush = Timer(const Duration(seconds: 4), () { if (mounted) setState(() => _words = null); });
    setState(() => _words = what);
  }

  void _move(Cell cell) {
    final ok = widget.onMove?.call(widget.selected!, cell) ?? false;
    _reject?.cancel();
    setState(() { _attempt = cell; _valid = ok; });
    if (ok) {
      unawaited(HapticFeedback.lightImpact());
    } else {
      _reject = Timer(const Duration(milliseconds: 500), () { if (mounted) setState(() => _attempt = null); });
    }
  }

  void _tap(Offset point) {
    final cell = cellAt(point);
    final hit = _hits.reversed.where((h) => h.rect.contains(point)).firstOrNull;
    if (hit != null && hit.id < 0) {
      final i = -hit.id - 1;
      final lines = [...chatter, ...?characterChatter[widget.character],
        ...festivalChatter.take(widget.upgrades['festival'] ?? 0)];
      _say('${names[i % names.length]}: ${lines[(i + DateTime.now().minute) % lines.length]}');
      return;
    }
    final onGround = _land.contains(cell) && !_places.values.any((p) => footprint(p).contains(cell));
    if (widget.buildMode && widget.selected != null && onGround) { _move(cell); return; }
    if (hit != null) {
      if (widget.buildMode) {
        widget.onSelect?.call(hit.id);
      } else {
        if (hit.id == widget.world.siteBuilding || (hit.id >= 52 && widget.world.site?.id == villageUpgrades[hit.id - 52].id)) {
          widget.onSite?.call();
        } else if (hit.id >= 52) {
          final u = villageUpgrades[hit.id - 52];
          _say('${u.name}, level ${widget.upgrades[u.id] ?? 0}. ${u.effect}.');
        } else if (hit.id >= 28) {
          final t = treasures[hit.id - 28];
          _say('${t.name}. ${t.line}');
        } else {
          final name = ages[hit.id ~/ 4].buildings[hit.id % 4].$1;
          _say(name);
        }
      }
      return;
    }
    if (widget.buildMode && widget.selected != null) _move(cell);
  }

  @override
  void dispose() {
    _hush?.cancel(); _reject?.cancel();
    _beat?.cancel(); _time.dispose(); _glide.dispose(); _camera.dispose(); _terrain?.dispose();
    for (final image in _images.values) { image.dispose(); }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
    if (_viewport != box.biggest) {
      _viewport = box.biggest;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) { _focus(widget.selected ?? _landmark, initial: !_ready); _ready = true; }
      });
    }
    final w = widget.world;
    return Semantics(
      label: '${widget.greeting == null ? '' : '${widget.greeting} '} ${ages[w.age].name}, ${w.finished} buildings stand. ${widget.treasures.length} treasures. '
          '${w.site != null ? 'Building ${w.name}, ${(w.progress * 100).round()}%.' : 'Builders waiting for your next choice.'} '
          '${widget.trouble == null ? '' : troublePanels[widget.trouble!]}.',
      child: Stack(children: [
        Positioned.fill(child: ColoredBox(color: _sea(_light))),
        Positioned.fill(child: InteractiveViewer(
          key: const ValueKey('island-camera'), transformationController: _camera, constrained: false,
          alignment: Alignment.topLeft, boundaryMargin: const EdgeInsets.all(1200), minScale: 0.6, maxScale: 3,
          onInteractionStart: (_) => _glide.stop(),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque, onTapUp: (d) => _tap(d.localPosition),
            child: SizedBox.fromSize(size: _mapSize, child: ValueListenableBuilder(valueListenable: _time, builder: (_, t, _) {
              return Stack(children: [
                RepaintBoundary(key: widget.snapshotKey, child: Stack(children: [
                  RepaintBoundary(child: CustomPaint(size: _mapSize, isComplex: true, painter: _TerrainPainter(_terrain!))),
                  CustomPaint(size: _mapSize, willChange: !_still, painter: _WorldPainter(
                    _land, _roads, _places, widget.treasures, _images, _paths, w, widget.residents, _light, t, _hits,
                    widget.buildMode ? widget.selected : null, widget.upgrades, widget.upgradePlaces,
                    widget.trouble, widget.character, widget.fireworks)),
                ])),
                if (widget.buildMode) Positioned.fill(child: IgnorePointer(child: CustomPaint(painter: _BuildPainter(
                  _land, widget.selected != null && widget.selected! >= 52 ? widget.upgradePlaces[widget.selected! - 52]
                      : widget.selected != null && widget.selected! >= 28 ? widget.treasures[widget.selected! - 28] : _places[widget.selected],
                  _attempt, _valid, widget.selected != null && widget.selected! >= 28 ? 1 : 2)))),
              ]);
            })),
          ),
        )),
        if (_words != null) Positioned(left: 24, right: 24, top: 120, child: Center(child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
          decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(18)),
          child: Text(_words!, textAlign: TextAlign.center, style: const TextStyle(color: ink, fontSize: 17))))),
      ]),
    );
  });
}

Color _sea(int light) => [const Color(0xFF51ADC2), const Color(0xFF688EAE), const Color(0xFF1D3F66)][light];
Color _tint(Color color, int light) => light == 0 ? color : Color.lerp(color, light == 2 ? const Color(0xFF152744) : const Color(0xFFBA8A80), light == 2 ? 0.42 : 0.22)!;
Path _quad(Offset a, Offset b, Offset c, Offset d) => Path()..moveTo(a.dx, a.dy)..lineTo(b.dx, b.dy)..lineTo(c.dx, c.dy)..lineTo(d.dx, d.dy)..close();
Path _tile(double x, double y, [double span = 1]) => _quad(project(x, y), project(x + span, y), project(x + span, y + span), project(x, y + span));

void _drawTerrain(Canvas canvas, Set<Cell> land, Set<Cell> roads, int age, int light, String? character) {
  canvas.drawRect(Offset.zero & _mapSize, Paint()..color = _sea(light));
  const materials = [0xFFB39364, 0xFFB39364, 0xFFBE785C, 0xFFB6ACA0, 0xFF96938B, 0xFF62696A, 0xFFDAD9C5];
  final sorted = land.toList()..sort((a, b) => (a.$1 + a.$2).compareTo(b.$1 + b.$2));
  for (final c in sorted) {
    final x = c.$1.toDouble(), y = c.$2.toDouble();
    // Patches of beach on an otherwise green coast
    final coast = (c.$1 * 5 + c.$2 * 3) % 11 < 4 &&
        [(c.$1 - 1, c.$2), (c.$1 + 1, c.$2), (c.$1, c.$2 - 1), (c.$1, c.$2 + 1)].any((n) => !land.contains(n));
    final grass = !coast && !roads.contains(c), dirt = _tint(const Color(0xFFB07C4F), light);
    final grassColor = character == 'Garden' ? 0xFF72B660 : character == 'Market' ? 0xFF89B755 : character == 'Festival' ? 0xFF80B966 : 0xFF7DBB4F;
    final base = _tint(Color(roads.contains(c) ? materials[age] : coast ? 0xFFE2CB88 : grassColor), light);
    for (final (edge, a, b, shade) in [
      ((c.$1, c.$2 + 1), project(x, y + 1), project(x + 1, y + 1), 0.22),
      ((c.$1 + 1, c.$2), project(x + 1, y + 1), project(x + 1, y), 0.42),
    ]) {
      if (land.contains(edge)) continue;
      for (var i = 0; i < 6; i++) {
        for (var j = 0; j < 4; j++) {
          final p = Offset.lerp(a, b, i / 6)! + Offset(0, j * 7.0);
          final q = Offset.lerp(a, b, (i + 1) / 6)! + Offset(0, j * 7.0);
          canvas.drawPath(_quad(p, q, q + const Offset(0, 7), p + const Offset(0, 7)), Paint()
            ..color = Color.lerp(grass && j > 0 ? dirt : base, ink, shade * (grass && j == 0 ? 0.6 : 1) + ((c.$1 * 7 + c.$2 * 11 + i * 3 + j) % 5) * 0.018)!);
        }
      }
    }
    canvas.drawPath(_tile(x, y), Paint()..color = base);
    for (var i = 0; i < 6; i++) {
      for (var j = 0; j < 6; j++) {
        final grain = roads.contains(c) && age == 4 ? 32 : roads.contains(c) && age == 5 ? 180 : 100;
        final noise = ((c.$1 * 17 + c.$2 * 31 + i * 13 + j * 7) % 9 - 4) / grain;
        canvas.drawPath(_tile(x + i / 6, y + j / 6, 1 / 6), Paint()..color = Color.lerp(base, noise < 0 ? ink : Colors.white, noise.abs())!);
      }
    }
    if (roads.contains(c) && (age == 2 || age == 3 || age == 6)) {
      final mortar = Paint()..color = Color.lerp(base, ink, 0.2)!..strokeWidth = 0.7;
      final rows = age == 2 ? 4 : age == 3 ? 2 : 3;
      for (var row = 0; row < rows; row++) {
        canvas.drawLine(project(x, y + row / rows), project(x + 1, y + row / rows), mortar);
        final joints = age == 2 ? (row.isEven ? [0.5] : [0.25, 0.75]) : [for (var j = 1; j < rows; j++) j / rows];
        for (final joint in joints) {
          canvas.drawLine(project(x + joint, y + row / rows), project(x + joint, y + (row + 1) / rows), mortar);
        }
      }
    }
  }
}

class _TerrainPainter extends CustomPainter {
  _TerrainPainter(this.picture);
  final ui.Picture picture;
  @override
  void paint(Canvas canvas, Size size) => canvas.drawPicture(picture);
  @override
  bool shouldRepaint(_TerrainPainter old) => picture != old.picture;
}

class _WorldPainter extends CustomPainter {
  _WorldPainter(this.land, this.roads, this.places, this.treasurePlaces, this.images, this.paths, this.world, this.residents, this.light, this.t, this.hits, this.selected,
      this.upgrades, this.upgradePlaces, this.trouble, this.character, this.fireworks);
  final Set<Cell> land, roads;
  final Map<int, Cell> places;
  final Map<int, Cell> treasurePlaces;
  final Map<String, ui.Image> images;
  final List<List<Cell>> paths;
  final World world;
  final int residents, light;
  final int? selected;
  final double t;
  final List<({Rect rect, int id})> hits;
  final Map<String, int> upgrades;
  final Map<int, Cell> upgradePlaces;
  final int? trouble;
  final String? character;
  final bool fireworks;

  @override
  void paint(Canvas canvas, Size size) {
    for (var i = 0; i < 80; i++) {
      final c = (i * 7 % 25, i * 13 % 25);
      if (land.contains(c)) continue;
      final p = cellCenter(c) + Offset(sin(t * 0.6 + i) * 5, 28);
      canvas.drawRect(Rect.fromCenter(center: p, width: 12, height: 2), Paint()..color = Colors.white.withValues(alpha: 0.06 + 0.06 * sin(t + i).abs()));
    }
    final occupied = {for (final p in places.values) ...footprint(p), ...treasurePlaces.values, ...upgradePlaces.values};
    final sprites = <({double depth, Offset foot, String asset, double width, int? id, bool mirror})>[
      for (final e in places.entries)
        (depth: (front(e.value).$1 + front(e.value).$2).toDouble(),
          foot: project(e.value.$1 + 2, e.value.$2 + 2) - Offset(0, selected == e.key ? 8 : 0),
          asset: 'assets/world/${ages[e.key ~/ 4].id}_${e.key % 4}.png', width: 128, id: e.key, mirror: false),
      for (final e in treasurePlaces.entries)
        (depth: e.value.$1 + e.value.$2 + 1.0,
          foot: cellCenter(e.value) - Offset(0, (selected == e.key + 28 ? 8 : 0) +
              (treasures[e.key].animal ? sin(t * 1.8 + e.key).abs() * 2 : 0)),
          asset: 'assets/treasures/${treasures[e.key].id}.png', width: 64 * 0.95, id: e.key + 28,
          mirror: treasures[e.key].animal && ((t / 9).floor() + e.key).isOdd),
      for (final e in upgradePlaces.entries)
        (depth: e.value.$1 + e.value.$2 + 1.0, foot: cellCenter(e.value) - Offset(0, selected == e.key + 52 ? 8 : 0),
          asset: 'assets/upgrades/${villageUpgrades[e.key].sprite}.png', width: 60, id: 52 + e.key, mirror: false),
      for (final c in land)
        if (!occupied.contains(c) && !roads.contains(c) && decor(c) > 0)
          (depth: c.$1 + c.$2 + 1.0, foot: cellCenter(c),
            asset: decor(c) <= 2 && (c.$1 * 7 + c.$2) % 3 < (upgrades['orchard'] ?? 0)
                ? 'assets/upgrades/up2_1.png' : 'assets/nature/${decor(c) - 1}.png',
            width: decor(c) <= 2 ? 48 : 30, id: null, mirror: false),
    ];
    final kinds = [for (var a = 0; a <= world.age; a++) ...ages[a].residents];
    final extra = (upgrades['families'] ?? 0) == 0 ? 0 : min(4, (upgrades['families'] ?? 0) + 1);
    final siteAt = places[world.siteBuilding] ?? (world.site == null ? null : upgradePlaces[villageUpgrades.indexWhere((u) => u.id == world.site!.id)]);
    // The town is only on screen between sessions, so the builders sit by the site and wait.
    final seated = siteAt == null || trouble != null ? 0 : min(3, residents);
    for (var i = 0; i < min(12 + extra, residents); i++) {
      if (i < seated) {
        final big = world.siteBuilding != null;
        final foot = big ? project(siteAt!.$1 + 2, siteAt.$2 + 2) : cellCenter(siteAt!);
        sprites.add((depth: (big ? front(siteAt).$1 + front(siteAt).$2 : siteAt.$1 + siteAt.$2 + 1) + 0.5 + i * 0.01, foot: foot + Offset([-38.0, 38.0, -14.0][i], [-8.0, -8.0, 8.0][i]),
          asset: 'assets/robots/${kinds[i % kinds.length]}.png', width: 30, id: -i - 1, mirror: i == 1));
        continue;
      }
      if (paths.isEmpty || paths[i % paths.length].isEmpty) {
        sprites.add((depth: 25 + i * 0.1, foot: cellCenter((11 + i % 3, 12 + i ~/ 3)),
          asset: 'assets/robots/${kinds[i % kinds.length]}.png', width: 30, id: -i - 1, mirror: i.isEven));
        continue;
      }
      final path = paths[i % paths.length];
      final travel = t * (trouble == null ? 0.42 + i % 3 * 0.035 : 1.25) + i * 0.7;
      final length = max(1, path.length - 1), cycle = travel % (2 * length);
      final along = cycle <= length ? cycle : 2 * length - cycle;
      final a = along.floor().clamp(0, path.length - 1), b = min(a + 1, path.length - 1), f = along - a;
      final x = path[a].$1 + (path[b].$1 - path[a].$1) * f + 0.5;
      final y = path[a].$2 + (path[b].$2 - path[a].$2) * f + 0.5;
      final right = (path[b].$1 - path[a].$1 - path[b].$2 + path[a].$2) * (cycle <= length ? 1 : -1) > 0;
      sprites.add((depth: x + y, foot: project(x, y) - Offset(0, sin(travel * pi * 2).abs() * 2),
        asset: 'assets/robots/${kinds[i % kinds.length]}.png', width: 30, id: -i - 1, mirror: right));
    }
    sprites.sort((a, b) => a.depth.compareTo(b.depth));
    hits.clear();
    for (final sprite in sprites) {
      final id = sprite.id, sits = id != null && id < 0 && id >= -seated;
      final height = sprite.width * (sits ? 0.8 + sin(t * 1.5 + id) * 0.02 : 1); // squashed low, breathing slowly
      final rect = Rect.fromLTWH(sprite.foot.dx - sprite.width / 2, sprite.foot.dy - height, sprite.width, height);
      final image = images[sprite.asset];
      if (id != null) hits.add((rect: rect, id: id));
      if (light == 2 && id != null && (world.built.contains(id) || id == 58)) {
        final glow = Rect.fromCenter(center: sprite.foot - const Offset(0, 23), width: 110, height: 90);
        canvas.drawOval(glow, Paint()..shader = const RadialGradient(colors: [Color(0x77FFD575), Color(0x00FFD575)]).createShader(glow));
      }
      if (image == null) {
        if (id != null) {
          canvas.drawCircle(sprite.foot - const Offset(0, 12), id < 0 ? 5 : 8, Paint()
            ..color = id >= 52 ? yellow : id >= 28 ? rarityColor(treasures[id - 28].rarity) : yellow);
        }
        continue;
      }
      canvas.save();
      if (sprite.mirror) { canvas.translate(sprite.foot.dx * 2, 0); canvas.scale(-1, 1); }
      final src = Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble());
      final paint = Paint()..filterQuality = FilterQuality.low;
      if (light > 0) paint.colorFilter = ColorFilter.mode(_tint(Colors.white, light), BlendMode.modulate);
      if (id != null && ((id < 28 && id == world.siteBuilding) ||
          (id >= 52 && world.site?.id == villageUpgrades[id - 52].id))) {
        canvas.drawImageRect(image, src, rect, Paint()..colorFilter = const ColorFilter.mode(Color(0x66FFFFFF), BlendMode.srcIn));
        final rise = (world.progress * 12).floor() / 12;
        canvas.save();
        canvas.clipRect(Rect.fromLTRB(rect.left, rect.bottom - rect.height * rise, rect.right, rect.bottom));
        canvas.drawImageRect(image, src, rect, paint);
        canvas.restore();
      } else {
        canvas.drawImageRect(image, src, rect, paint);
      }
      canvas.restore();
    }
    final troubleAt = siteAt ?? (places.isEmpty ? (12, 12) : places.values.last);
    if (trouble != null) {
      final foot = cellCenter(troubleAt), rect = Rect.fromLTWH(foot.dx - 48, foot.dy - 90, 96, 96);
      final image = images['assets/upgrades/trouble_$trouble.png'];
      if (image != null) {
        canvas.drawImageRect(image, Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()), rect, Paint());
      } else {
        canvas.drawCircle(foot - const Offset(0, 35), 13, Paint()..color = const Color(0xFFDCAC63));
      }
    }
    for (final c in roads) {
      final code = c.$1 * 7 + c.$2 * 11, foot = cellCenter(c);
      if (code % 5 == 0 && (upgrades['lanterns'] ?? 0) > (code ~/ 5) % 3) {
        final p = foot + const Offset(18, -24);
        canvas.drawLine(p, p + const Offset(0, 24), Paint()..color = ink..strokeWidth = 2);
        canvas.drawCircle(p, 4, Paint()..color = const Color(0xFFFFD575));
        if (light == 2) {
          final glow = Rect.fromCircle(center: p, radius: 24);
          canvas.drawOval(glow, Paint()..shader = const RadialGradient(colors: [Color(0x88FFD575), Color(0x00FFD575)]).createShader(glow));
        }
      }
      if (character != null && code % 5 == 0) {
        if (character == 'Garden') {
          canvas.drawRect(Rect.fromCenter(center: foot + const Offset(20, -6), width: 14, height: 6), Paint()..color = const Color(0xFFB07751));
          for (var i = 0; i < 3; i++) {
            canvas.drawCircle(foot + Offset(15 + i * 5, -12), 3, Paint()..color = const Color(0xFFFFD7D7));
          }
        } else {
          final p = foot - const Offset(0, 54);
          canvas.drawLine(p - const Offset(24, 0), p + const Offset(24, 0), Paint()..color = ink..strokeWidth = 1);
          for (var i = 0; i < 4; i++) {
            final q = p + Offset(-20 + i * 12, 0);
            canvas.drawPath(Path()..moveTo(q.dx, q.dy)..lineTo(q.dx + 8, q.dy)..lineTo(q.dx + 4, q.dy + 10)..close(),
              Paint()..color = character == 'Market' ? const Color(0xFFF0BC66) : [yellow, const Color(0xFFEF7890)][i % 2]);
          }
        }
      }
    }
    if (fireworks && (upgrades['festival'] ?? 0) > 0) {
      for (var i = 0; i < 12; i++) {
        final radius = 12 + (t * 18 % 48), p = cellCenter(troubleAt) - const Offset(0, 125);
        canvas.drawCircle(p + Offset(cos(i * pi / 6), sin(i * pi / 6)) * radius, 3,
          Paint()..color = [yellow, const Color(0xFFFF80AE), Colors.white][i % 3]);
      }
    }
  }
  @override
  bool shouldRepaint(_WorldPainter old) => true;
}

class _BuildPainter extends CustomPainter {
  _BuildPainter(this.land, this.selected, this.attempt, this.valid, this.span);
  final Set<Cell> land;
  final Cell? selected, attempt;
  final bool valid;
  final double span;
  @override
  void paint(Canvas canvas, Size size) {
    for (final c in land) {
      canvas.drawPath(_tile(c.$1.toDouble(), c.$2.toDouble()), Paint()..color = const Color(0x66FFFFFF)..style = PaintingStyle.stroke..strokeWidth = 0.7);
    }
    for (final (at, color) in [(selected, yellow), (attempt, valid ? const Color(0xFF5DFF92) : const Color(0xFFFF635A))]) {
      if (at == null) continue;
      canvas.drawPath(_tile(at.$1.toDouble(), at.$2.toDouble(), span), Paint()..color = color.withValues(alpha: 0.16));
      canvas.drawPath(_tile(at.$1.toDouble(), at.$2.toDouble(), span), Paint()..color = color..style = PaintingStyle.stroke..strokeWidth = 2);
    }
  }
  @override
  bool shouldRepaint(_BuildPainter old) => true;
}
