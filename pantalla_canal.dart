import 'dart:async';
import 'dart:io';
import 'dart:ui';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:youtube_explode_dart/youtube_explode_dart.dart';
import 'motor_youtube.dart';
import 'gestor_descargas.dart';
import 'gestor_batch.dart';
import 'pantalla_progreso_batch.dart';

// ═══════════════════════════════════════════════════════════════════════════
// PANTALLA CANAL — WHITE MODERN DESIGN — CENTRO DE CONTROL DEL CREADOR
// Diseño ultra moderno blanco estilo Google Material 3 + Apple HIG
// ═══════════════════════════════════════════════════════════════════════════

// Funciones utilitarias de formato
String _formatViews(int? views) {
  if (views == null) return "--";
  if (views >= 1000000) return "${(views / 1000000).toStringAsFixed(1)}M";
  if (views >= 1000) return "${(views / 1000).toStringAsFixed(1)}K";
  return "$views";
}

class PantallaCanal extends StatefulWidget {
  final String channelId;
  final MotorYoutube motor;
  final GestorDescargas gestor;

  const PantallaCanal({
    super.key,
    required this.channelId,
    required this.motor,
    required this.gestor,
  });

  @override
  State<PantallaCanal> createState() => _PantallaCanalState();
}

class _PantallaCanalState extends State<PantallaCanal>
    with TickerProviderStateMixin {

  // ═══════════════════════════════════════════
  // ESTADO
  // ═══════════════════════════════════════════
  bool _cargando = true;
  bool _error = false;
  Channel? _canal;
  List<Video> _videos = [];
  List<Video> _shorts = [];
  List<Video> _todosLosVideos = [];
  List<Map<String, dynamic>> _playlists = [];
  bool _cargandoPlaylists = false;
  bool _playlistsCargadas = false;

  // Stream de paginación
  ChannelUploadStream? _uploadStream;
  bool _cargandoMas = false;
  bool _todoCargado = false;
  final Set<String> _shortVideoIds = {}; // IDs de shorts identificados por tab InnerTube

  // Enriquecimiento de engagement (views exactos + likes)
  final Map<String, Map<String, int>> _enrichedStats = {}; // videoId → {viewCount, likeCount}
  bool _enriching = false;
  int _enrichedCount = 0;

  // Filtros y ordenación
  _OrdenVideo _ordenActual = _OrdenVideo.recientes;
  _FiltroTipo _filtroTipo = _FiltroTipo.todos;
  String _busqueda = '';
  final TextEditingController _buscadorCtrl = TextEditingController();
  bool _mostrandoBuscador = false;

  // Multi-select
  bool _modoSeleccion = false;
  final Set<String> _seleccionados = {};

  // Tabs
  late TabController _tabController;
  int _tabActual = 0;

  // Animaciones
  late AnimationController _fadeCtrl;
  late Animation<double> _fadeAnim;
  late AnimationController _pulseCtrl;
  late AnimationController _shimmerCtrl;

  // Insights expandido
  bool _insightsExpanded = false;

  // ═══════════════════════════════════════════
  // 🎨 PALETA BLANCA MODERNA
  // ═══════════════════════════════════════════
  static const _bg = Color(0xFFF8F9FB);
  static const _bgCard = Colors.white;
  static const _bgCardHover = Color(0xFFF1F3F8);
  static const _bgSurface = Color(0xFFFFFFFF);
  static const _accent = Color(0xFF6366F1);      // Indigo moderno
  static const _accentLight = Color(0xFF818CF8);
  static const _accentSoft = Color(0xFFEEF2FF);
  static const _rose = Color(0xFFF43F5E);
  static const _blue = Color(0xFF3B82F6);
  static const _green = Color(0xFF10B981);
  static const _amber = Color(0xFFF59E0B);
  static const _orange = Color(0xFFF97316);
  static const _cyan = Color(0xFF06B6D4);
  static const _textMain = Color(0xFF0F172A);
  static const _textSec = Color(0xFF64748B);
  static const _textTer = Color(0xFF94A3B8);
  static const _border = Color(0xFFE2E8F0);
  static const _shadow = Color(0x0A000000);

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 4, vsync: this);
    _tabController.addListener(() {
      if (_tabController.indexIsChanging) return;
      setState(() => _tabActual = _tabController.index);
      if (_tabController.index == 2 && !_playlistsCargadas) {
        _cargarPlaylists();
      }
    });

    _fadeCtrl = AnimationController(vsync: this, duration: const Duration(milliseconds: 600));
    _fadeAnim = CurvedAnimation(parent: _fadeCtrl, curve: Curves.easeOutCubic);
    _pulseCtrl = AnimationController(vsync: this, duration: const Duration(seconds: 2))..repeat(reverse: true);
    _shimmerCtrl = AnimationController(vsync: this, duration: const Duration(milliseconds: 1500))..repeat();

    _cargarCanal();
  }

  @override
  void dispose() {
    _tabController.dispose();
    _fadeCtrl.dispose();
    _pulseCtrl.dispose();
    _shimmerCtrl.dispose();
    _buscadorCtrl.dispose();
    _uploadStream?.dispose();
    super.dispose();
  }

  // ═══════════════════════════════════════════
  // LÓGICA DE CARGA — TODOS LOS VÍDEOS SIN LÍMITES
  //
  // Estrategia:
  //   1. obtenerDatosCanal() carga lote inicial rápido (~50 vídeos)
  //   2. Mostramos la UI inmediatamente con ese lote
  //   3. ChannelUploadStream carga TODOS los vídeos restantes en background
  //   4. _clasificarVideos() deduplica automáticamente
  // ═══════════════════════════════════════════
  Future<void> _cargarCanal() async {
    try {
      final datos = await widget.motor.obtenerDatosCanal(widget.channelId);
      if (!mounted) return;

      if (datos != null) {
        final todosIniciales = datos['todos'] as List<Video>;
        // Cargar IDs de shorts identificados por InnerTube
        final initialShortIds = datos['shortVideoIds'] as Set<String>?;
        if (initialShortIds != null) _shortVideoIds.addAll(initialShortIds);

        _clasificarVideos(todosIniciales);

        setState(() {
          _canal = datos['canal'] as Channel;
          _cargando = false;
        });

        _fadeCtrl.forward();

        // ══════════════════════════════════════════════
        // BACKGROUND LOADING — CARGA COMPLETA SIN LÍMITES
        //
        // ChannelUploadStream pagina:
        //   1. InnerTube Videos tab (continuación)
        //   2. InnerTube Shorts tab (continuación)
        //   3. UU playlist como complemento
        //
        // Pasamos ambos continuation tokens y los shortVideoIds
        // para que el stream sepa clasificar correctamente.
        // ══════════════════════════════════════════════
        _uploadStream = ChannelUploadStream(
          widget.channelId,
          motor: widget.motor,
          videosContToken: datos['innertubeContToken'] as String?,
          shortsContToken: datos['innertubeShortsContToken'] as String?,
          initialShortIds: _shortVideoIds,
        );
        _cargarTodosEnBackground();
      } else {
        if (mounted) setState(() { _error = true; _cargando = false; });
      }
    } catch (e) {
      debugPrint("❌ Error cargando canal: $e");
      if (mounted) setState(() { _error = true; _cargando = false; });
    }
  }

  Future<void> _cargarTodosEnBackground() async {
    if (_uploadStream == null) {
      if (mounted) setState(() => _todoCargado = true);
      return;
    }

    int sinNuevos = 0; // Contador de lotes sin vídeos nuevos (ya deduplicados)

    while (!_uploadStream!.isExhausted && mounted) {
      try {
        final nuevos = await _uploadStream!.fetchNext(100);
        if (nuevos.isEmpty) break;

        if (mounted) {
          // Sincronizar IDs de shorts desde el stream ANTES de clasificar
          _shortVideoIds.addAll(_uploadStream!.shortVideoIds);

          final antesCount = _todosLosVideos.length;
          setState(() => _clasificarVideos(nuevos));
          final nuevosReales = _todosLosVideos.length - antesCount;

          // Si no hubo vídeos nuevos reales (todos duplicados),
          // incrementar contador. Si llega a 5 lotes sin nuevos = ya cargamos todo
          // (aumentado de 3 a 5 porque ahora hay 3 fases: Videos, Shorts, UU playlist)
          if (nuevosReales == 0) {
            sinNuevos++;
            if (sinNuevos >= 5) {
              debugPrint("✅ Background: 5 lotes sin vídeos nuevos → canal completo");
              break;
            }
          } else {
            sinNuevos = 0; // Reset si encontramos nuevos
          }
        }
        // Pausa entre lotes para no bloquear la UI
        await Future.delayed(const Duration(milliseconds: 150));
      } catch (e) {
        debugPrint("⚠️ Error en background loading: $e");
        break;
      }
    }

    debugPrint("✅ Background loading completo: ${_todosLosVideos.length} vídeos totales (${_videos.length} vídeos + ${_shorts.length} shorts)");
    if (mounted) setState(() => _todoCargado = true);

    // ══════════════════════════════════════════════
    // FASE 2: ENRIQUECER CON VIEWS EXACTOS + LIKES
    // InnerTube browse solo da views abreviados y 0 likes.
    // El endpoint /next da views exactos + likes reales.
    // ══════════════════════════════════════════════
    _enriquecerEngagementEnBackground();
  }

  /// Enriquece TODOS los vídeos con views exactos y likes usando /next endpoint.
  /// Procesa en lotes de 5 con delays para no saturar la API.
  /// Actualiza la UI progresivamente.
  Future<void> _enriquecerEngagementEnBackground() async {
    if (!mounted || _todosLosVideos.isEmpty) return;

    setState(() => _enriching = true);
    debugPrint("🔄 Iniciando enriquecimiento de engagement para ${_todosLosVideos.length} vídeos...");

    try {
      final videoIds = _todosLosVideos.map((v) => v.id.value).toList();

      await widget.motor.batchEnrichVideos(
        videoIds,
        batchSize: 5,
        batchDelay: const Duration(milliseconds: 400),
        onBatchDone: (processed, total, results) {
          if (!mounted) return;
          setState(() {
            _enrichedStats.addAll(results);
            _enrichedCount = processed;
          });

          if (processed % 50 == 0 || processed == total) {
            int totalLikes = 0;
            for (var v in _todosLosVideos) {
              totalLikes += _getLikes(v);
            }
            debugPrint("📊 Enriquecimiento: $processed/$total — Likes acumulados: $totalLikes");
          }
        },
      );
    } catch (e) {
      debugPrint("⚠️ Error en enriquecimiento: $e");
    }

    if (mounted) {
      setState(() => _enriching = false);
      debugPrint("✅ Enriquecimiento completo: ${_enrichedStats.length} vídeos enriquecidos, Total likes: $_totalLikes, Total views: $_totalViews");
    }
  }

  void _clasificarVideos(List<Video> nuevos) {
    final existingIds = _todosLosVideos.map((v) => v.id.value).toSet();
    for (var v in nuevos) {
      if (existingIds.contains(v.id.value)) continue; // Evitar duplicados
      _todosLosVideos.add(v);
      // Clasificar usando:
      //   1. _shortVideoIds (identificados por InnerTube Shorts tab) — más fiable
      //   2. Duración <= 62s como fallback
      if (_shortVideoIds.contains(v.id.value) || (v.duration != null && v.duration!.inSeconds > 0 && v.duration!.inSeconds <= 62)) {
        _shorts.add(v);
        _shortVideoIds.add(v.id.value); // Asegurar consistencia
      } else {
        _videos.add(v);
      }
    }
  }

  Future<void> _cargarMasVideos() async {
    if (_cargandoMas || _todoCargado || _uploadStream == null) return;
    setState(() => _cargandoMas = true);
    try {
      final nuevos = await _uploadStream!.fetchNext(100);
      if (mounted && nuevos.isNotEmpty) {
        _shortVideoIds.addAll(_uploadStream!.shortVideoIds);
        setState(() => _clasificarVideos(nuevos));
      }
      if (nuevos.isEmpty || _uploadStream!.isExhausted) _todoCargado = true;
    } catch (_) {}
    if (mounted) setState(() => _cargandoMas = false);
  }

  Future<void> _cargarPlaylists() async {
    if (_canal == null || _cargandoPlaylists) return;
    setState(() => _cargandoPlaylists = true);
    try {
      final pls = await widget.motor.buscarPlaylistsCanal(_canal!.title);
      if (mounted) {
        setState(() { _playlists = pls; _cargandoPlaylists = false; _playlistsCargadas = true; });
      }
    } catch (_) {
      if (mounted) setState(() { _cargandoPlaylists = false; _playlistsCargadas = true; });
    }
  }

  bool _onScrollNotification(ScrollNotification notification) {
    if (notification is ScrollUpdateNotification && notification.metrics.extentAfter < 600) {
      _cargarMasVideos();
    }
    return false;
  }

  // ═══════════════════════════════════════════
  // ACCIONES
  // ═══════════════════════════════════════════
  void _mostrarDetalleVideo(Video video) {
    HapticFeedback.mediumImpact();
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _VideoDetailSheet(
        video: video,
        motor: widget.motor,
        gestor: widget.gestor,
        channelName: _canal?.title ?? '',
      ),
    );
  }

  void _descargarSeleccionados() {
    if (_seleccionados.isEmpty) return;
    HapticFeedback.heavyImpact();
    final videosADescargar = _todosLosVideos.where((v) => _seleccionados.contains(v.id.value)).toList();
    _mostrarConfiguracionBatch(videosADescargar);
  }

  void _descargarTodoElCanal() {
    if (_todosLosVideos.isEmpty) return;
    HapticFeedback.heavyImpact();
    _mostrarConfiguracionBatch(_todosLosVideos);
  }

  void _descargarSoloAudio() {
    if (_todosLosVideos.isEmpty) return;
    HapticFeedback.heavyImpact();
    GestorBatch.instance.addToQueue(_todosLosVideos, "Audio", _canal!.title);
    setState(() { _modoSeleccion = false; _seleccionados.clear(); });
    Navigator.push(context, MaterialPageRoute(builder: (_) => const PantallaProgresoBatch()));
  }

  void _descargarSoloShorts() {
    if (_shorts.isEmpty) return;
    HapticFeedback.heavyImpact();
    _mostrarConfiguracionBatch(_shorts);
  }

  void _descargarTop10() {
    var sorted = List<Video>.from(_todosLosVideos);
    sorted.sort((a, b) => _getViews(b).compareTo(_getViews(a)));
    final top = sorted.take(10).toList();
    if (top.isEmpty) return;
    HapticFeedback.heavyImpact();
    _mostrarConfiguracionBatch(top);
  }

  void _mostrarConfiguracionBatch(List<Video> videos) {
    showDialog(
      context: context,
      builder: (ctx) => _DialogoConfiguracionBatch(
        cantidad: videos.length,
        onConfirmar: (quality) {
          Navigator.pop(ctx);
          GestorBatch.instance.addToQueue(videos, quality, _canal!.title);
          setState(() { _modoSeleccion = false; _seleccionados.clear(); });
          Navigator.push(context, MaterialPageRoute(builder: (_) => const PantallaProgresoBatch()));
        },
      ),
    );
  }

  void _descargarPlaylistCompleta(String playlistId, String titulo) async {
    HapticFeedback.heavyImpact();
    _mostrarSnack("Cargando playlist: $titulo...", icon: Icons.playlist_play_rounded);

    final datos = await widget.motor.obtenerVideosPlaylist(playlistId);
    if (!mounted) return;

    if (datos == null || (datos['videos'] as List).isEmpty) {
      _mostrarSnack("No se pudieron obtener los vídeos", esError: true);
      return;
    }

    final videos = datos['videos'] as List<Video>;
    if (!mounted) return;

    showDialog(
      context: context,
      builder: (ctx) => _DialogoPlaylistDetalle(
        titulo: titulo,
        videos: videos,
        onDescargarTodos: () {
          Navigator.pop(ctx);
          _mostrarConfiguracionBatch(videos);
        },
        onDescargarUno: (video) {
          Navigator.pop(ctx);
          _mostrarDetalleVideo(video);
        },
      ),
    );
  }

  void _toggleSeleccion(String videoId) {
    HapticFeedback.selectionClick();
    setState(() {
      if (_seleccionados.contains(videoId)) {
        _seleccionados.remove(videoId);
        if (_seleccionados.isEmpty) _modoSeleccion = false;
      } else {
        _seleccionados.add(videoId);
      }
    });
  }

  void _seleccionarTodos(List<Video> videos) {
    HapticFeedback.mediumImpact();
    setState(() {
      final todosIds = videos.map((v) => v.id.value).toSet();
      if (_seleccionados.containsAll(todosIds)) {
        _seleccionados.removeAll(todosIds);
        if (_seleccionados.isEmpty) _modoSeleccion = false;
      } else {
        _seleccionados.addAll(todosIds);
      }
    });
  }

  void _mostrarSnack(String msg, {IconData icon = Icons.info_rounded, bool esError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      behavior: SnackBarBehavior.floating,
      backgroundColor: esError ? _rose : _accent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      margin: const EdgeInsets.all(16),
      content: Row(children: [
        Icon(icon, color: Colors.white, size: 20),
        const SizedBox(width: 12),
        Expanded(child: Text(msg, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600, fontSize: 13))),
      ]),
      duration: const Duration(seconds: 3),
    ));
  }

  // ═══════════════════════════════════════════
  // FILTROS INTELIGENTES
  // ═══════════════════════════════════════════
  List<Video> _aplicarFiltros(List<Video> lista) {
    List<Video> resultado = List.from(lista);

    switch (_filtroTipo) {
      case _FiltroTipo.soloLargos:
        resultado = resultado.where((v) => v.duration != null && v.duration!.inMinutes >= 10).toList();
        break;
      case _FiltroTipo.soloCortos:
        resultado = resultado.where((v) => v.duration != null && v.duration!.inMinutes < 10).toList();
        break;
      case _FiltroTipo.soloShorts:
        resultado = resultado.where((v) => _shortVideoIds.contains(v.id.value) || (v.duration != null && v.duration!.inSeconds > 0 && v.duration!.inSeconds <= 62)).toList();
        break;
      case _FiltroTipo.todos:
        break;
    }

    if (_busqueda.isNotEmpty) {
      final q = _busqueda.toLowerCase();
      resultado = resultado.where((v) => v.title.toLowerCase().contains(q)).toList();
    }

    switch (_ordenActual) {
      case _OrdenVideo.recientes:
      // InnerTube ya devuelve los vídeos en orden cronológico (recientes primero).
      // Solo reordenar si la mayoría tiene fecha. Si no, preservar el orden original.
        final conFecha = resultado.where((v) => v.uploadDate != null).length;
        if (conFecha > resultado.length * 0.5) {
          // La mayoría tiene fecha → ordenar por fecha, preservando orden relativo para los sin fecha
          final indexed = resultado.asMap().entries.toList();
          indexed.sort((a, b) {
            final dateA = a.value.uploadDate;
            final dateB = b.value.uploadDate;
            if (dateA != null && dateB != null) return dateB.compareTo(dateA);
            if (dateA != null) return -1; // Con fecha va antes
            if (dateB != null) return 1;
            return a.key.compareTo(b.key); // Sin fecha: mantener orden original
          });
          resultado = indexed.map((e) => e.value).toList();
        }
        // Si la mayoría no tiene fecha, el orden de InnerTube ya es correcto
        break;
      case _OrdenVideo.antiguos:
        final conFecha = resultado.where((v) => v.uploadDate != null).length;
        if (conFecha > resultado.length * 0.5) {
          final indexed = resultado.asMap().entries.toList();
          indexed.sort((a, b) {
            final dateA = a.value.uploadDate;
            final dateB = b.value.uploadDate;
            if (dateA != null && dateB != null) return dateA.compareTo(dateB);
            if (dateA != null) return -1;
            if (dateB != null) return 1;
            return b.key.compareTo(a.key); // Sin fecha: invertir orden original
          });
          resultado = indexed.map((e) => e.value).toList();
        } else {
          resultado = resultado.reversed.toList(); // Invertir orden de InnerTube
        }
        break;
      case _OrdenVideo.masVistos:
        resultado.sort((a, b) => _getViews(b).compareTo(_getViews(a)));
        break;
      case _OrdenVideo.menosVistos:
        resultado.sort((a, b) => _getViews(a).compareTo(_getViews(b)));
        break;
      case _OrdenVideo.masLargos:
        resultado.sort((a, b) => (b.duration?.inSeconds ?? 0).compareTo(a.duration?.inSeconds ?? 0));
        break;
      case _OrdenVideo.masCortos:
        resultado.sort((a, b) => (a.duration?.inSeconds ?? 0).compareTo(b.duration?.inSeconds ?? 0));
        break;
    }
    return resultado;
  }

  // ═══════════════════════════════════════════
  // ANALYTICS / INSIGHTS — usa datos enriquecidos si disponibles
  // ═══════════════════════════════════════════
  /// Obtiene views para un video (enriquecido o original)
  int _getViews(Video v) => _enrichedStats[v.id.value]?['viewCount'] ?? v.engagement.viewCount ?? 0;
  /// Obtiene likes para un video (enriquecido o original)
  int _getLikes(Video v) => _enrichedStats[v.id.value]?['likeCount'] ?? v.engagement.likeCount ?? 0;

  int get _totalViews => _todosLosVideos.fold<int>(0, (s, v) => s + _getViews(v));
  int get _totalLikes => _todosLosVideos.fold<int>(0, (s, v) => s + _getLikes(v));
  double get _avgViews => _todosLosVideos.isEmpty ? 0 : _totalViews / _todosLosVideos.length;
  Duration get _totalDuration => _todosLosVideos.fold<Duration>(Duration.zero, (s, v) => s + (v.duration ?? Duration.zero));
  Video? get _mostViewed {
    if (_todosLosVideos.isEmpty) return null;
    return _todosLosVideos.reduce((a, b) => _getViews(a) >= _getViews(b) ? a : b);
  }
  Video? get _longestVideo {
    if (_todosLosVideos.isEmpty) return null;
    return _todosLosVideos.reduce((a, b) => (a.duration?.inSeconds ?? 0) >= (b.duration?.inSeconds ?? 0) ? a : b);
  }

  // ═══════════════════════════════════════════
  // BUILD PRINCIPAL
  // ═══════════════════════════════════════════
  @override
  Widget build(BuildContext context) {
    if (_cargando) return _buildCargando();
    if (_error) return _buildError();

    final screenW = MediaQuery.of(context).size.width;
    final _isDesktop = screenW > 700;

    return Scaffold(
      backgroundColor: _bg,
      body: FadeTransition(
        opacity: _fadeAnim,
        child: NestedScrollView(
          headerSliverBuilder: (ctx, innerBoxIsScrolled) => [
            _buildSliverAppBar(),
            _buildQuickActions(),
            _buildInsightsPanel(),
            _buildStickyTabBar(),
          ],
          body: NotificationListener<ScrollNotification>(
            onNotification: _onScrollNotification,
            child: TabBarView(
              controller: _tabController,
              children: [
                _buildVideoListWrapper(_aplicarFiltros(_videos), false, _isDesktop),
                _buildVideoListWrapper(_aplicarFiltros(_shorts), true, _isDesktop),
                _buildListaPlaylists(),
                _buildToolsTab(),
              ],
            ),
          ),
        ),
      ),
      floatingActionButton: _modoSeleccion ? _buildFabSeleccion() : null,
    );
  }

  Widget _buildVideoListWrapper(List<Video> items, bool esShorts, bool isDesktop) {
    if (items.isEmpty && !_todoCargado) {
      // Usar SingleChildScrollView para que nunca haya overflow vertical
      return SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 32),
          child: Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
            SizedBox(width: 40, height: 40, child: CircularProgressIndicator(color: _accent, strokeWidth: 3)),
            const SizedBox(height: 16),
            Text("Cargando vídeos... (${_todosLosVideos.length} encontrados)",
                style: const TextStyle(color: _textSec, fontSize: 13, fontWeight: FontWeight.w500)),
            const SizedBox(height: 6),
            const Text("Se cargan automáticamente", style: TextStyle(color: _textTer, fontSize: 11)),
          ])),
        ),
      );
    }
    if (items.isEmpty) return _buildEstadoVacio("Sin contenido", "No se encontraron videos con estos filtros.", Icons.videocam_off_rounded);
    if (esShorts) return _buildShortsGrid(items, isDesktop);
    return isDesktop ? _buildVideoGrid(items) : _buildVideoList(items);
  }

  // ═══════════════════════════════════════════
  // SLIVER APP BAR — WHITE CLEAN
  // ═══════════════════════════════════════════
  Widget _buildSliverAppBar() {
    final screenW = MediaQuery.of(context).size.width;
    final isDesktop = screenW > 700;
    final expandedH = isDesktop ? 280.0 : 280.0; // Reduced from 320 to prevent bottom overflow
    final avatarSize = isDesktop ? 100.0 : 80.0;

    return SliverAppBar(
      expandedHeight: expandedH,
      pinned: true,
      elevation: 0,
      backgroundColor: _bgSurface,
      surfaceTintColor: Colors.transparent,
      leading: Padding(
        padding: const EdgeInsets.all(8.0),
        child: _ModernIconButton(icon: Icons.arrow_back_rounded, onTap: () => Navigator.pop(context)),
      ),
      actions: [
        Padding(
          padding: const EdgeInsets.all(8.0),
          child: _ModernIconButton(
            icon: Icons.search_rounded,
            active: _mostrandoBuscador,
            onTap: () => setState(() => _mostrandoBuscador = !_mostrandoBuscador),
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(right: 8.0),
          child: _ModernIconButton(
            icon: _modoSeleccion ? Icons.close_rounded : Icons.checklist_rtl_rounded,
            active: _modoSeleccion,
            onTap: () => setState(() { _modoSeleccion = !_modoSeleccion; if (!_modoSeleccion) _seleccionados.clear(); }),
          ),
        ),
      ],
      flexibleSpace: FlexibleSpaceBar(
        background: Container(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter, end: Alignment.bottomCenter,
              colors: [_accent.withOpacity(0.06), _bg],
            ),
          ),
          child: SafeArea(
            child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
              const SizedBox(height: 40),
              // Avatar con sombra suave
              Container(
                width: avatarSize, height: avatarSize,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  boxShadow: [
                    BoxShadow(color: _accent.withOpacity(0.15), blurRadius: 30, spreadRadius: 2),
                    BoxShadow(color: Colors.black.withOpacity(0.08), blurRadius: 20, offset: const Offset(0, 8)),
                  ],
                ),
                child: ClipOval(
                  child: Image.network(_canal!.logoUrl, fit: BoxFit.cover,
                    errorBuilder: (c, e, s) => Container(
                      color: _accentSoft,
                      child: const Icon(Icons.person_rounded, size: 40, color: _accent),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              Text(
                _canal!.title,
                style: const TextStyle(color: _textMain, fontSize: 22, fontWeight: FontWeight.w800, letterSpacing: -0.5),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 6),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 5),
                decoration: BoxDecoration(
                  color: _accentSoft,
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  const Icon(Icons.people_alt_rounded, size: 14, color: _accent),
                  const SizedBox(width: 6),
                  Text(_formatSubscribers(_canal!.subscribersCount),
                      style: const TextStyle(color: _accent, fontSize: 12, fontWeight: FontWeight.w700)),
                ]),
              ),
              const SizedBox(height: 14),
              // Barra de búsqueda animada
              AnimatedContainer(
                duration: const Duration(milliseconds: 400), curve: Curves.easeOutCubic,
                height: _mostrandoBuscador ? 52 : 0,
                margin: EdgeInsets.only(top: _mostrandoBuscador ? 4 : 0, left: 24, right: 24),
                child: _mostrandoBuscador ? Container(
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(16),
                    boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.06), blurRadius: 20, offset: const Offset(0, 4))],
                    border: Border.all(color: _border),
                  ),
                  child: TextField(
                    controller: _buscadorCtrl, autofocus: true,
                    style: const TextStyle(color: _textMain, fontSize: 14, fontWeight: FontWeight.w500),
                    decoration: InputDecoration(
                      hintText: "Buscar en el canal...",
                      hintStyle: const TextStyle(color: _textTer),
                      border: InputBorder.none,
                      contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
                      prefixIcon: const Icon(Icons.search_rounded, color: _accent, size: 20),
                      suffixIcon: _busqueda.isNotEmpty
                          ? IconButton(icon: const Icon(Icons.clear_rounded, size: 18, color: _textSec), onPressed: () { _buscadorCtrl.clear(); setState(() => _busqueda = ''); })
                          : null,
                    ),
                    onChanged: (v) => setState(() => _busqueda = v),
                  ),
                ) : null,
              ),
            ]),
          ),
        ),
      ),
    );
  }

  // ═══════════════════════════════════════════
  // QUICK ACTIONS — ACCIONES RÁPIDAS ÚNICAS
  // ═══════════════════════════════════════════
  Widget _buildQuickActions() {
    final isDesktop = MediaQuery.of(context).size.width > 700;
    return SliverToBoxAdapter(
      child: Container(
        height: isDesktop ? 105 : 100,
        margin: const EdgeInsets.only(top: 4),
        child: ListView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          children: [
            _QuickActionCard(icon: Icons.download_rounded, label: "Todo el Canal", count: "${_todosLosVideos.length}",
                gradient: [_accent, _accentLight], onTap: _descargarTodoElCanal, wide: isDesktop),
            _QuickActionCard(icon: Icons.headphones_rounded, label: "Solo Audio", count: "MP3",
                gradient: [_rose, _rose.withOpacity(0.7)], onTap: _descargarSoloAudio, wide: isDesktop),
            _QuickActionCard(icon: Icons.electric_bolt_rounded, label: "Shorts", count: "${_shorts.length}",
                gradient: [_orange, _amber], onTap: _descargarSoloShorts, wide: isDesktop),
            _QuickActionCard(icon: Icons.star_rounded, label: "Top 10", count: "🔥",
                gradient: [_cyan, _blue], onTap: _descargarTop10, wide: isDesktop),
            _QuickActionCard(icon: Icons.share_rounded, label: "Compartir", count: "Link",
                gradient: [_green, _green.withOpacity(0.7)], onTap: () => _copiarAlPortapapeles(_canal!.url), wide: isDesktop),
          ],
        ),
      ),
    );
  }

  // ═══════════════════════════════════════════
  // INSIGHTS PANEL — ANALYTICS ÚNICOS
  // ═══════════════════════════════════════════
  Widget _buildInsightsPanel() {
    return SliverToBoxAdapter(
      child: GestureDetector(
        onTap: () => setState(() => _insightsExpanded = !_insightsExpanded),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 400), curve: Curves.easeOutCubic,
          margin: const EdgeInsets.fromLTRB(16, 4, 16, 8),
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: _border),
            boxShadow: [BoxShadow(color: _shadow, blurRadius: 20, offset: const Offset(0, 4))],
          ),
          child: Column(children: [
            // Header
            Row(children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(color: _accentSoft, borderRadius: BorderRadius.circular(10)),
                child: const Icon(Icons.insights_rounded, size: 18, color: _accent),
              ),
              const SizedBox(width: 12),
              const Expanded(child: Text("Channel Insights", style: TextStyle(color: _textMain, fontWeight: FontWeight.w700, fontSize: 15))),
              if (!_todoCargado || _enriching) SizedBox(width: 16, height: 16, child: CircularProgressIndicator(color: _accent, strokeWidth: 2)),
              const SizedBox(width: 8),
              AnimatedRotation(
                turns: _insightsExpanded ? 0.5 : 0,
                duration: const Duration(milliseconds: 300),
                child: const Icon(Icons.expand_more_rounded, color: _textSec),
              ),
            ]),

            const SizedBox(height: 12),

            // Stats rápidos (siempre visibles)
            Row(children: [
              _MiniStat(icon: Icons.videocam_rounded, value: "${_videos.length}", label: "Videos", color: _accent),
              _MiniStat(icon: Icons.electric_bolt_rounded, value: "${_shorts.length}", label: "Shorts", color: _rose),
              _MiniStat(icon: Icons.visibility_rounded, value: _formatBigNumber(_totalViews), label: "Views", color: _blue),
              _MiniStat(icon: Icons.schedule_rounded, value: "${_totalDuration.inHours}h", label: "Contenido", color: _green),
            ]),

            // Expandido: insights detallados
            AnimatedCrossFade(
              firstChild: const SizedBox.shrink(),
              secondChild: Column(children: [
                const SizedBox(height: 16),
                const Divider(color: _border, height: 1),
                const SizedBox(height: 16),

                // Fila 2: Insights avanzados
                Row(children: [
                  _MiniStat(icon: Icons.thumb_up_rounded,
                      value: _totalLikes > 0 ? _formatBigNumber(_totalLikes) : (_enriching ? "..." : "--"),
                      label: _enriching ? "Likes (${(_enrichedCount * 100 / (_todosLosVideos.isEmpty ? 1 : _todosLosVideos.length)).toInt()}%)" : "Likes total",
                      color: _accent),
                  _MiniStat(icon: Icons.bar_chart_rounded, value: _formatBigNumber(_avgViews.toInt()), label: "Avg views", color: _amber),
                  _MiniStat(icon: Icons.movie_rounded, value: "${_todosLosVideos.length}", label: "Total vids", color: _cyan),
                  _MiniStat(icon: Icons.timer_rounded, value: _formatDurationShort(_totalDuration), label: "Duración", color: _orange),
                ]),

                // Vídeo más popular
                if (_mostViewed != null) ...[
                  const SizedBox(height: 16),
                  _InsightHighlight(
                    icon: Icons.trending_up_rounded,
                    label: "MÁS POPULAR",
                    title: _mostViewed!.title,
                    value: "${_formatBigNumber(_getViews(_mostViewed!))} views",
                    color: _rose,
                    onTap: () => _mostrarDetalleVideo(_mostViewed!),
                  ),
                ],

                // Vídeo más largo
                if (_longestVideo != null) ...[
                  const SizedBox(height: 10),
                  _InsightHighlight(
                    icon: Icons.timer_rounded,
                    label: "MÁS LARGO",
                    title: _longestVideo!.title,
                    value: _formatDuration(_longestVideo!.duration),
                    color: _blue,
                    onTap: () => _mostrarDetalleVideo(_longestVideo!),
                  ),
                ],
              ]),
              crossFadeState: _insightsExpanded ? CrossFadeState.showSecond : CrossFadeState.showFirst,
              duration: const Duration(milliseconds: 400),
            ),
          ]),
        ),
      ),
    );
  }

  // ═══════════════════════════════════════════
  // STICKY TAB BAR + FILTROS
  // ═══════════════════════════════════════════
  Widget _buildStickyTabBar() {
    final bool showFilters = _tabActual < 2;
    final double barHeight = showFilters ? 100.0 : 48.0;

    return SliverPersistentHeader(
      pinned: true,
      delegate: _SliverAppBarDelegate(minHeight: barHeight, maxHeight: barHeight,
        child: Container(
          decoration: BoxDecoration(
            color: Colors.white.withOpacity(0.97),
            boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.05), blurRadius: 12, offset: const Offset(0, 2))],
          ),
          child: ClipRect(child: BackdropFilter(filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              TabBar(
                controller: _tabController,
                isScrollable: true,
                indicatorColor: _accent,
                indicatorWeight: 3,
                indicatorSize: TabBarIndicatorSize.label,
                labelColor: _accent,
                unselectedLabelColor: _textSec,
                dividerColor: Colors.transparent,
                padding: const EdgeInsets.symmetric(horizontal: 8),
                labelPadding: const EdgeInsets.symmetric(horizontal: 12),
                labelStyle: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12, letterSpacing: 0.5),
                unselectedLabelStyle: const TextStyle(fontWeight: FontWeight.w600, fontSize: 12),
                tabs: [
                  Tab(child: Row(mainAxisSize: MainAxisSize.min, children: [const Icon(Icons.videocam_rounded, size: 15), const SizedBox(width: 4), Text("VIDEOS (${_videos.length})")])),
                  Tab(child: Row(mainAxisSize: MainAxisSize.min, children: [const Icon(Icons.electric_bolt_rounded, size: 15), const SizedBox(width: 4), Text("SHORTS (${_shorts.length})")])),
                  const Tab(child: Row(mainAxisSize: MainAxisSize.min, children: [Icon(Icons.playlist_play_rounded, size: 15), SizedBox(width: 4), Text("PLAYLISTS")])),
                  const Tab(child: Row(mainAxisSize: MainAxisSize.min, children: [Icon(Icons.build_rounded, size: 15), SizedBox(width: 4), Text("TOOLS")])),
                ],
              ),
              // ── FILTROS PREMIUM ─────────────────────
              if (showFilters) Expanded(child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Row(children: [
                  // Selector de modo
                  if (_modoSeleccion) ...[
                    _FilterChip(label: "Todos", icon: Icons.select_all_rounded, active: false, type: _ChipType.action,
                        onTap: () { final lista = _tabActual == 0 ? _aplicarFiltros(_videos) : _aplicarFiltros(_shorts); _seleccionarTodos(lista); }),
                    const SizedBox(width: 6),
                    _FilterChip(label: "${_seleccionados.length}", icon: Icons.check_circle_rounded, active: true, type: _ChipType.action, onTap: () {}),
                    const SizedBox(width: 6),
                    Container(width: 1, height: 22, color: _border),
                    const SizedBox(width: 6),
                  ],
                  // ── FILTRO TIPO: contenedor segmentado ──
                  Expanded(child: ListView(
                    scrollDirection: Axis.horizontal,
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 3),
                        decoration: BoxDecoration(
                          color: _bg,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: _border.withOpacity(0.6)),
                        ),
                        child: Row(mainAxisSize: MainAxisSize.min, children: [
                          ..._FiltroTipo.values.map((f) => _SegmentChip(
                            label: f.label, icon: f.icono, active: _filtroTipo == f,
                            onTap: () => setState(() => _filtroTipo = f),
                          )),
                        ]),
                      ),
                      const SizedBox(width: 10),
                      // ── SORT: dropdown estilo ──
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 3),
                        decoration: BoxDecoration(
                          color: _bg,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: _border.withOpacity(0.6)),
                        ),
                        child: Row(mainAxisSize: MainAxisSize.min, children: [
                          ..._OrdenVideo.values.map((o) => _SegmentChip(
                            label: o.label, icon: o.icono, active: _ordenActual == o,
                            isSort: true,
                            onTap: () => setState(() => _ordenActual = o),
                          )),
                        ]),
                      ),
                      const SizedBox(width: 12),
                    ],
                  )),
                ]),
              )),
            ]),
          )),
        ),
      ),
    );
  }

  // ═══════════════════════════════════════════
  // LISTAS
  // ═══════════════════════════════════════════
  Widget _buildVideoList(List<Video> videos) {
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 80),
      itemCount: videos.length + 1,
      itemBuilder: (ctx, i) {
        if (i == videos.length) return _buildLoadingIndicator();
        return _buildVideoCard(videos[i], i);
      },
    );
  }

  /// Grid layout para pantallas anchas (Windows/Desktop)
  Widget _buildVideoGrid(List<Video> videos) {
    final screenW = MediaQuery.of(context).size.width;
    int cols = 2;
    if (screenW > 1100) cols = 3;
    if (screenW > 1500) cols = 4;

    return GridView.builder(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 80),
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: cols,
        childAspectRatio: 0.68, // Más alto para acomodar engagement bar + action buttons
        crossAxisSpacing: 16,
        mainAxisSpacing: 16,
      ),
      itemCount: videos.length + 1,
      itemBuilder: (ctx, i) {
        if (i == videos.length) return _buildLoadingIndicator();
        return _buildVideoCard(videos[i], i);
      },
    );
  }

  Widget _buildShortsGrid(List<Video> shorts, bool isDesktop) {
    final screenW = MediaQuery.of(context).size.width;
    int cols = 3;
    double aspect = 0.55;
    if (isDesktop) {
      cols = screenW > 1200 ? 6 : (screenW > 900 ? 5 : 4);
      aspect = 0.52;
    }

    return GridView.builder(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 80),
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: cols,
        childAspectRatio: aspect,
        crossAxisSpacing: isDesktop ? 14 : 10,
        mainAxisSpacing: isDesktop ? 14 : 10,
      ),
      itemCount: shorts.length,
      itemBuilder: (ctx, i) => _buildShortCard(shorts[i], i),
    );
  }

  Widget _buildListaPlaylists() {
    if (_cargandoPlaylists) return const Center(child: CircularProgressIndicator(color: _accent));
    if (_playlists.isEmpty) return _buildEstadoVacio("Sin playlists", "No se encontraron playlists públicas", Icons.playlist_play_rounded);
    final isDesktop = MediaQuery.of(context).size.width > 700;
    if (isDesktop) {
      return GridView.builder(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 80),
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: MediaQuery.of(context).size.width > 1100 ? 3 : 2,
          childAspectRatio: 3.0, // Slightly more height to prevent overflow
          crossAxisSpacing: 14,
          mainAxisSpacing: 14,
        ),
        itemCount: _playlists.length,
        itemBuilder: (ctx, i) => _buildPlaylistCard(_playlists[i], i),
      );
    }
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 80),
      itemCount: _playlists.length,
      itemBuilder: (ctx, i) => _buildPlaylistCard(_playlists[i], i),
    );
  }

  // ═══════════════════════════════════════════
  // TOOLS TAB — FUNCIONES ÚNICAS
  // ═══════════════════════════════════════════
  Widget _buildToolsTab() {
    final isDesktop = MediaQuery.of(context).size.width > 700;
    final toolCards = <Widget>[
      _ToolCard(icon: Icons.rocket_launch_rounded, title: "Descarga Masiva",
          description: "Descarga todos los vídeos del canal con un clic. Elige calidad global.",
          color: _accent, tags: ["${_todosLosVideos.length} vídeos", "Auto-organiza por carpetas"], onTap: _descargarTodoElCanal),
      _ToolCard(icon: Icons.headphones_rounded, title: "Podcast Mode",
          description: "Convierte todo el canal en audio MP3. Perfecto para escuchar como podcast.",
          color: _rose, tags: ["Solo audio", "Ahorra datos", "MP3/M4A"], onTap: _descargarSoloAudio),
      _ToolCard(icon: Icons.star_rounded, title: "Top 10 Populares",
          description: "Descarga automáticamente los 10 vídeos más vistos del canal.",
          color: _amber, tags: [if (_mostViewed != null) "${_formatBigNumber(_getViews(_mostViewed!))} views top", "Lo mejor del canal"], onTap: _descargarTop10),
      _ToolCard(icon: Icons.electric_bolt_rounded, title: "Todos los Shorts",
          description: "Descarga todos los Shorts del canal de golpe.",
          color: _orange, tags: ["${_shorts.length} shorts", "Rápido"], onTap: _descargarSoloShorts),
      _ToolCard(icon: Icons.analytics_rounded, title: "Resumen del Canal",
          description: "Copia un análisis completo del canal al portapapeles.",
          color: _cyan, tags: ["Stats", "Exportar", "Análisis"], onTap: _exportarResumen),
      _ToolCard(icon: Icons.copy_all_rounded, title: "Copiar Todos los Links",
          description: "Copia todos los enlaces de los vídeos del canal al portapapeles.",
          color: _green, tags: ["${_todosLosVideos.length} enlaces", "Texto plano"], onTap: _copiarTodosLosLinks),
      _ToolCard(icon: Icons.filter_list_rounded, title: "Exportar Lista de Vídeos",
          description: "Genera una lista con títulos, views y duración de todos los vídeos.",
          color: _blue, tags: ["CSV", "Organización"], onTap: _exportarListaVideos),
    ];

    if (isDesktop) {
      return GridView.builder(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 80),
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: MediaQuery.of(context).size.width > 1100 ? 3 : 2,
          childAspectRatio: 2.6,
          crossAxisSpacing: 14,
          mainAxisSpacing: 14,
        ),
        itemCount: toolCards.length,
        itemBuilder: (ctx, i) => toolCards[i],
      );
    }

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 80),
      children: [
        const Text("Herramientas del Canal", style: TextStyle(color: _textMain, fontSize: 20, fontWeight: FontWeight.w800)),
        const SizedBox(height: 4),
        const Text("Funciones exclusivas que no encontrarás en otro lugar", style: TextStyle(color: _textSec, fontSize: 13)),
        const SizedBox(height: 20),
        ...toolCards,
        const SizedBox(height: 20),
      ],
    );
  }

  void _exportarResumen() {
    final buffer = StringBuffer();
    buffer.writeln("═══ ANÁLISIS DE CANAL ═══");
    buffer.writeln("Canal: ${_canal!.title}");
    buffer.writeln("Suscriptores: ${_formatSubscribers(_canal!.subscribersCount)}");
    buffer.writeln("Total vídeos: ${_videos.length}");
    buffer.writeln("Total shorts: ${_shorts.length}");
    buffer.writeln("Views totales: ${_formatBigNumber(_totalViews)}");
    buffer.writeln("Likes totales: ${_formatBigNumber(_totalLikes)}");
    buffer.writeln("Promedio views/vídeo: ${_formatBigNumber(_avgViews.toInt())}");
    buffer.writeln("Duración total contenido: ${_totalDuration.inHours}h ${_totalDuration.inMinutes % 60}m");
    if (_mostViewed != null) {
      buffer.writeln("\n🔥 Vídeo más popular: ${_mostViewed!.title}");
      buffer.writeln("   Views: ${_formatBigNumber(_getViews(_mostViewed!))}");
    }
    if (_longestVideo != null) {
      buffer.writeln("\n⏱️ Vídeo más largo: ${_longestVideo!.title}");
      buffer.writeln("   Duración: ${_formatDuration(_longestVideo!.duration)}");
    }
    buffer.writeln("\n═══ Generado con Trollana Edit Flash ═══");

    Clipboard.setData(ClipboardData(text: buffer.toString()));
    _mostrarSnack("Resumen copiado al portapapeles ✅", icon: Icons.check_circle_rounded);
  }

  void _copiarTodosLosLinks() {
    final links = _todosLosVideos.map((v) => v.url).join('\n');
    Clipboard.setData(ClipboardData(text: links));
    _mostrarSnack("${_todosLosVideos.length} enlaces copiados ✅", icon: Icons.check_circle_rounded);
  }

  void _exportarListaVideos() {
    final buffer = StringBuffer();
    buffer.writeln("Título,Views,Likes,Duración,URL");
    for (var v in _todosLosVideos) {
      final title = v.title.replaceAll(',', ' ');
      buffer.writeln("$title,${_getViews(v)},${_getLikes(v)},${_formatDuration(v.duration)},${v.url}");
    }
    Clipboard.setData(ClipboardData(text: buffer.toString()));
    _mostrarSnack("Lista CSV copiada al portapapeles ✅", icon: Icons.check_circle_rounded);
  }

  // ═══════════════════════════════════════════
  // CARD VIDEO — DISEÑO BLANCO MODERNO
  // ═══════════════════════════════════════════
  Widget _buildVideoCard(Video video, int index) {
    final seleccionado = _seleccionados.contains(video.id.value);
    final views = _getViews(video);
    final likes = _getLikes(video);
    final likeRatio = views > 0 ? (likes / views * 100).clamp(0, 100) : 0.0;
    // Mejor calidad de thumbnail: maxRes > high > medium
    final thumbUrl = video.thumbnails.maxResUrl.isNotEmpty
        ? video.thumbnails.maxResUrl
        : video.thumbnails.highResUrl;

    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0.0, end: 1.0),
      duration: Duration(milliseconds: 400 + (index * 35).clamp(0, 200)),
      curve: Curves.easeOutCubic,
      builder: (ctx, val, child) => Opacity(opacity: val, child: Transform.translate(offset: Offset(0, 16 * (1 - val)), child: child)),
      child: GestureDetector(
        onTap: () { if (_modoSeleccion) { _toggleSeleccion(video.id.value); } else { _mostrarDetalleVideo(video); } },
        onLongPress: () { if (!_modoSeleccion) { HapticFeedback.mediumImpact(); setState(() { _modoSeleccion = true; _seleccionados.add(video.id.value); }); } },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 300),
          margin: const EdgeInsets.only(bottom: 14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(22),
            color: Colors.white,
            boxShadow: [
              BoxShadow(color: seleccionado ? _accent.withOpacity(0.18) : Colors.black.withOpacity(0.06), blurRadius: seleccionado ? 28 : 20, offset: const Offset(0, 6)),
            ],
            border: Border.all(color: seleccionado ? _accent : _border.withOpacity(0.5), width: seleccionado ? 2.5 : 0.5),
          ),
          child: Column(children: [
            // ── THUMBNAIL ──────────────────
            Stack(children: [
              ClipRRect(borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
                  child: AspectRatio(aspectRatio: 16 / 9,
                      child: Image.network(thumbUrl, fit: BoxFit.cover,
                          errorBuilder: (c, e, s) => Container(color: _bgCardHover, child: const Icon(Icons.broken_image_rounded, color: _textTer, size: 40))))),
              // Gradient overlay premium
              Positioned.fill(child: Container(decoration: BoxDecoration(
                  borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
                  gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter,
                      colors: [Colors.transparent, Colors.transparent, Colors.black.withOpacity(0.45)],
                      stops: const [0.0, 0.5, 1.0])))),
              // Duración — pill premium
              if (video.duration != null)
                Positioned(bottom: 10, right: 10, child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                    decoration: BoxDecoration(color: Colors.black.withOpacity(0.8), borderRadius: BorderRadius.circular(8),
                        boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.3), blurRadius: 6)]),
                    child: Text(_formatDuration(video.duration), style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 12, letterSpacing: 0.3)))),
              // Checkbox o play badge
              Positioned(top: 10, right: 10, child: _modoSeleccion
                  ? AnimatedContainer(duration: const Duration(milliseconds: 200), width: 30, height: 30,
                  decoration: BoxDecoration(color: seleccionado ? _accent : Colors.white.withOpacity(0.9), shape: BoxShape.circle,
                      border: Border.all(color: seleccionado ? _accent : Colors.white, width: 2),
                      boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.12), blurRadius: 8)]),
                  child: seleccionado ? const Icon(Icons.check, size: 16, color: Colors.white) : null)
                  : Container(padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(color: Colors.white.withOpacity(0.95), shape: BoxShape.circle,
                      boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.12), blurRadius: 10)]),
                  child: const Icon(Icons.play_arrow_rounded, color: _accent, size: 18))),
              // Views + Likes overlay izquierda abajo
              Positioned(bottom: 10, left: 10, child: Row(children: [
                Container(padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    decoration: BoxDecoration(color: Colors.black.withOpacity(0.7), borderRadius: BorderRadius.circular(8),
                        boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.2), blurRadius: 4)]),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      const Icon(Icons.visibility_rounded, size: 12, color: Colors.white70),
                      const SizedBox(width: 4),
                      Text(_formatViews(views), style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w700)),
                    ])),
                const SizedBox(width: 6),
                Container(padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    decoration: BoxDecoration(color: Colors.black.withOpacity(0.7), borderRadius: BorderRadius.circular(8)),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      const Icon(Icons.thumb_up_rounded, size: 11, color: Colors.white70),
                      const SizedBox(width: 4),
                      Text(_formatViews(likes), style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w700)),
                    ])),
              ])),
            ]),

            // ── CONTENIDO ──────────────────
            Padding(padding: const EdgeInsets.fromLTRB(14, 12, 14, 10), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              // Título
              Text(video.title, maxLines: 2, overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: _textMain, fontWeight: FontWeight.w700, fontSize: 14, height: 1.35, letterSpacing: -0.2)),
              const SizedBox(height: 10),

              // ── BARRA DE ENGAGEMENT ──
              Row(children: [
                // Engagement ratio visual
                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                    Icon(Icons.favorite_rounded, size: 11, color: _rose.withOpacity(0.7)),
                    const SizedBox(width: 4),
                    Text("${likeRatio.toStringAsFixed(1)}% engagement", style: TextStyle(color: _textTer, fontSize: 10, fontWeight: FontWeight.w600)),
                  ]),
                  const SizedBox(height: 5),
                  ClipRRect(borderRadius: BorderRadius.circular(3),
                      child: SizedBox(height: 3, child: LinearProgressIndicator(
                        value: likeRatio / 100.0,
                        backgroundColor: _border.withOpacity(0.4),
                        color: likeRatio > 5 ? _green : (likeRatio > 2 ? _amber : _rose),
                      ))),
                ])),
                const SizedBox(width: 12),
                // Fecha
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(color: _bg, borderRadius: BorderRadius.circular(8)),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    Icon(Icons.schedule_rounded, size: 12, color: _textTer),
                    const SizedBox(width: 4),
                    Text(_formatDate(video.uploadDate), style: TextStyle(color: _textSec, fontSize: 10, fontWeight: FontWeight.w600)),
                  ]),
                ),
              ]),
            ])),

            // ── QUICK ACTIONS BAR ──────────
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: _bg.withOpacity(0.7),
                borderRadius: const BorderRadius.vertical(bottom: Radius.circular(20)),
                border: Border(top: BorderSide(color: _border.withOpacity(0.4))),
              ),
              child: Row(children: [
                _CardActionBtn(icon: Icons.download_rounded, label: "Descargar", color: _accent,
                    onTap: () { widget.gestor.procesarEnlace(video.url); _mostrarSnack("Descarga iniciada: ${video.title}", icon: Icons.download_rounded); }),
                _CardActionBtn(icon: Icons.link_rounded, label: "Copiar link", color: _blue,
                    onTap: () => _copiarAlPortapapeles(video.url)),
                _CardActionBtn(icon: Icons.info_outline_rounded, label: "Detalles", color: _textSec,
                    onTap: () => _mostrarDetalleVideo(video)),
              ]),
            ),
          ]),
        ),
      ),
    );
  }

  Widget _buildShortCard(Video video, int index) {
    final seleccionado = _seleccionados.contains(video.id.value);
    final views = _getViews(video);
    final likes = _getLikes(video);
    final thumbUrl = video.thumbnails.maxResUrl.isNotEmpty
        ? video.thumbnails.maxResUrl
        : video.thumbnails.highResUrl;

    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0.0, end: 1.0),
      duration: Duration(milliseconds: 300 + (index * 35).clamp(0, 180)),
      curve: Curves.easeOutCubic,
      builder: (ctx, val, child) => Opacity(opacity: val, child: Transform.scale(scale: 0.92 + 0.08 * val, child: child)),
      child: GestureDetector(
        onTap: () { if (_modoSeleccion) { _toggleSeleccion(video.id.value); } else { _mostrarDetalleVideo(video); } },
        onLongPress: () { if (!_modoSeleccion) { HapticFeedback.mediumImpact(); setState(() { _modoSeleccion = true; _seleccionados.add(video.id.value); }); } },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            boxShadow: [
              BoxShadow(color: seleccionado ? _rose.withOpacity(0.2) : Colors.black.withOpacity(0.08), blurRadius: seleccionado ? 20 : 14, offset: const Offset(0, 5)),
            ],
            border: Border.all(color: seleccionado ? _rose : Colors.transparent, width: seleccionado ? 2.5 : 0),
          ),
          child: ClipRRect(borderRadius: BorderRadius.circular(16),
              child: Stack(fit: StackFit.expand, children: [
                // Thumbnail alta calidad
                Image.network(thumbUrl, fit: BoxFit.cover, errorBuilder: (c, e, s) => Container(color: _bgCardHover,
                    child: const Icon(Icons.electric_bolt_rounded, color: _textTer, size: 28))),
                // Gradient premium doble
                Container(decoration: BoxDecoration(gradient: LinearGradient(
                    begin: Alignment.topCenter, end: Alignment.bottomCenter,
                    colors: [Colors.black.withOpacity(0.3), Colors.transparent, Colors.transparent, Colors.black.withOpacity(0.85)],
                    stops: const [0.0, 0.2, 0.45, 1.0]))),
                // Selection check
                if (_modoSeleccion)
                  Positioned(top: 8, right: 8, child: Container(width: 24, height: 24,
                      decoration: BoxDecoration(color: seleccionado ? _rose : Colors.white.withOpacity(0.85), shape: BoxShape.circle,
                          border: Border.all(color: Colors.white, width: 1.5),
                          boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.15), blurRadius: 6)]),
                      child: seleccionado ? const Icon(Icons.check, size: 14, color: Colors.white) : null)),
                // Shorts bolt badge (solo sin modo selección)
                if (!_modoSeleccion)
                  Positioned(top: 8, right: 8, child: Container(
                      padding: const EdgeInsets.all(5),
                      decoration: BoxDecoration(
                          gradient: LinearGradient(colors: [_rose, _orange]),
                          shape: BoxShape.circle,
                          boxShadow: [BoxShadow(color: _rose.withOpacity(0.35), blurRadius: 8)]),
                      child: const Icon(Icons.electric_bolt_rounded, color: Colors.white, size: 11))),
                // Views + Likes badges top-left
                Positioned(top: 8, left: 8, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Container(padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                      decoration: BoxDecoration(color: Colors.black.withOpacity(0.65), borderRadius: BorderRadius.circular(6)),
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        const Icon(Icons.play_arrow_rounded, size: 10, color: Colors.white70),
                        const SizedBox(width: 3),
                        Text(_formatViews(views), style: const TextStyle(color: Colors.white, fontSize: 9, fontWeight: FontWeight.w800)),
                      ])),
                  if (likes > 0) ...[
                    const SizedBox(height: 4),
                    Container(padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                        decoration: BoxDecoration(color: Colors.black.withOpacity(0.65), borderRadius: BorderRadius.circular(6)),
                        child: Row(mainAxisSize: MainAxisSize.min, children: [
                          const Icon(Icons.thumb_up_rounded, size: 9, color: Colors.white70),
                          const SizedBox(width: 3),
                          Text(_formatViews(likes), style: const TextStyle(color: Colors.white, fontSize: 9, fontWeight: FontWeight.w700)),
                        ])),
                  ],
                ])),
                // Title + download en la parte inferior
                Positioned(bottom: 0, left: 0, right: 0, child: Container(
                  padding: const EdgeInsets.fromLTRB(8, 16, 8, 8),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                    Text(video.title, maxLines: 2, overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w700, height: 1.25,
                            shadows: [Shadow(color: Colors.black87, blurRadius: 6)])),
                    const SizedBox(height: 6),
                    // Mini download button
                    GestureDetector(
                      onTap: () { widget.gestor.procesarEnlace(video.url); _mostrarSnack("⚡ Descargando short", icon: Icons.electric_bolt_rounded); },
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                        decoration: BoxDecoration(color: Colors.white.withOpacity(0.2), borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: Colors.white.withOpacity(0.3))),
                        child: const Row(mainAxisSize: MainAxisSize.min, children: [
                          Icon(Icons.download_rounded, size: 11, color: Colors.white),
                          SizedBox(width: 4),
                          Text("Descargar", style: TextStyle(color: Colors.white, fontSize: 9, fontWeight: FontWeight.w700)),
                        ]),
                      ),
                    ),
                  ]),
                )),
              ])),
        ),
      ),
    );
  }

  Widget _buildPlaylistCard(Map<String, dynamic> playlist, int index) {
    final titulo = playlist['titulo'] as String? ?? 'Playlist';
    final conteo = playlist['conteo'] as int? ?? 0;
    final thumbUrl = playlist['thumbnailUrl'] as String? ?? '';
    final id = playlist['id'] as String;

    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0.0, end: 1.0),
      duration: Duration(milliseconds: 400 + index * 60),
      curve: Curves.easeOutCubic,
      builder: (ctx, val, child) => Opacity(opacity: val, child: Transform.translate(offset: Offset(0, 14 * (1 - val)), child: child)),
      child: GestureDetector(
        onTap: () => _descargarPlaylistCompleta(id, titulo),
        child: Container(
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: Colors.white, borderRadius: BorderRadius.circular(20),
            boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.05), blurRadius: 18, offset: const Offset(0, 5))],
            border: Border.all(color: _border.withOpacity(0.5)),
          ),
          child: Row(children: [
            // Thumbnail con overlay
            ClipRRect(borderRadius: const BorderRadius.horizontal(left: Radius.circular(18)),
                child: Stack(alignment: Alignment.center, children: [
                  SizedBox(width: 125, height: 92, child: Image.network(thumbUrl, fit: BoxFit.cover,
                      errorBuilder: (c, e, s) => Container(color: _bgCardHover, child: const Icon(Icons.playlist_play_rounded, color: _textTer, size: 30)))),
                  Container(width: 125, height: 92, decoration: BoxDecoration(
                      gradient: LinearGradient(colors: [_accent.withOpacity(0.6), _accentLight.withOpacity(0.5)]))),
                  Column(mainAxisSize: MainAxisSize.min, children: [
                    Container(padding: const EdgeInsets.all(8), decoration: BoxDecoration(color: Colors.white.withOpacity(0.2), shape: BoxShape.circle),
                        child: const Icon(Icons.playlist_play_rounded, color: Colors.white, size: 24)),
                    const SizedBox(height: 4),
                    Container(padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                        decoration: BoxDecoration(color: Colors.black.withOpacity(0.3), borderRadius: BorderRadius.circular(6)),
                        child: Text("$conteo vídeos", style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 10))),
                  ]),
                ])),
            // Info
            Expanded(child: Padding(padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(titulo, maxLines: 2, overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: _textMain, fontWeight: FontWeight.w700, fontSize: 14, letterSpacing: -0.2)),
                  const SizedBox(height: 6),
                  Row(children: [
                    Icon(Icons.touch_app_rounded, size: 12, color: _accent.withOpacity(0.6)),
                    const SizedBox(width: 4),
                    Text("Ver detalles", style: TextStyle(color: _accent.withOpacity(0.7), fontSize: 11, fontWeight: FontWeight.w600)),
                  ]),
                ]))),
            // Arrow
            Padding(padding: const EdgeInsets.only(right: 14), child: Container(padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(color: _accentSoft, borderRadius: BorderRadius.circular(14),
                    boxShadow: [BoxShadow(color: _accent.withOpacity(0.06), blurRadius: 6)]),
                child: const Icon(Icons.arrow_forward_ios_rounded, color: _accent, size: 16))),
          ]),
        ),
      ),
    );
  }

  Widget _buildFabSeleccion() {
    return Container(
      decoration: BoxDecoration(borderRadius: BorderRadius.circular(18),
          boxShadow: [BoxShadow(color: _accent.withOpacity(0.3), blurRadius: 20, offset: const Offset(0, 6))]),
      child: FloatingActionButton.extended(
        onPressed: _descargarSeleccionados,
        backgroundColor: _accent,
        elevation: 0,
        icon: const Icon(Icons.download_rounded, color: Colors.white),
        label: Text("Descargar (${_seleccionados.length})", style: const TextStyle(fontWeight: FontWeight.w800, color: Colors.white)),
      ),
    );
  }

  // ═══════════════════════════════════════════
  // ESTADOS ESPECIALES
  // ═══════════════════════════════════════════
  Widget _buildLoadingIndicator() {
    if (_todoCargado) return Center(child: Padding(padding: const EdgeInsets.all(20),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
          decoration: BoxDecoration(color: _green.withOpacity(0.08), borderRadius: BorderRadius.circular(12),
              border: Border.all(color: _green.withOpacity(0.2))),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.check_circle_rounded, size: 16, color: _green),
            const SizedBox(width: 8),
            Flexible(child: Text("${_todosLosVideos.length} vídeos cargados ✓ (canal completo)", style: const TextStyle(color: _green, fontSize: 12, fontWeight: FontWeight.w600))),
          ]),
        )));
    if (!_cargandoMas && _todosLosVideos.isEmpty) return const SizedBox.shrink();
    return Center(child: Padding(padding: const EdgeInsets.all(20), child: Column(mainAxisSize: MainAxisSize.min, children: [
      SizedBox(width: 36, height: 36, child: CircularProgressIndicator(color: _accent, strokeWidth: 3)),
      const SizedBox(height: 12),
      Text("Cargando todos los vídeos... (${_todosLosVideos.length} encontrados)", style: const TextStyle(color: _textSec, fontSize: 12, fontWeight: FontWeight.w600)),
      const SizedBox(height: 4),
      Text("${_videos.length} vídeos + ${_shorts.length} shorts", style: const TextStyle(color: _textTer, fontSize: 11)),
    ])));
  }

  Widget _buildCargando() {
    return Scaffold(backgroundColor: _bg, body: SafeArea(
      child: Center(child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
        AnimatedBuilder(animation: _pulseCtrl, builder: (_, __) => Container(width: 80, height: 80,
            decoration: BoxDecoration(shape: BoxShape.circle, color: _accentSoft,
                boxShadow: [BoxShadow(color: _accent.withOpacity(0.08 + 0.06 * _pulseCtrl.value), blurRadius: 30 + 10 * _pulseCtrl.value)]),
            child: const Icon(Icons.cloud_download_rounded, color: _accent, size: 36))),
        const SizedBox(height: 24),
        const Text("Conectando con el canal...", style: TextStyle(color: _textMain, fontSize: 16, fontWeight: FontWeight.w700)),
        const SizedBox(height: 8),
        const Text("Obteniendo todos los vídeos publicados", style: TextStyle(color: _textSec, fontSize: 13)),
        const SizedBox(height: 20),
        SizedBox(width: 200, child: ClipRRect(borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(backgroundColor: _border, color: _accent, minHeight: 4))),
      ]))),
    ));
  }

  Widget _buildError() {
    return Scaffold(backgroundColor: _bg, body: Center(child: Container(
        margin: const EdgeInsets.all(32), padding: const EdgeInsets.all(32),
        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(28), border: Border.all(color: _border),
            boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.06), blurRadius: 30, offset: const Offset(0, 10))]),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Container(padding: const EdgeInsets.all(16), decoration: BoxDecoration(color: _rose.withOpacity(0.08), shape: BoxShape.circle),
              child: const Icon(Icons.wifi_off_rounded, size: 40, color: _rose)),
          const SizedBox(height: 20),
          const Text("Error de conexión", style: TextStyle(color: _textMain, fontSize: 20, fontWeight: FontWeight.w800)),
          const SizedBox(height: 8),
          const Text("No se pudo conectar con el canal.\nVerifica tu conexión.", textAlign: TextAlign.center, style: TextStyle(color: _textSec, fontSize: 13)),
          const SizedBox(height: 24),
          Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            ElevatedButton.icon(
              onPressed: () { setState(() { _cargando = true; _error = false; }); _cargarCanal(); },
              icon: const Icon(Icons.refresh_rounded, color: Colors.white),
              label: const Text("Reintentar", style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
              style: ElevatedButton.styleFrom(backgroundColor: _accent, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)), padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14)),
            ),
            const SizedBox(width: 12),
            OutlinedButton(
              onPressed: () => Navigator.pop(context),
              style: OutlinedButton.styleFrom(shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)), side: const BorderSide(color: _border), padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14)),
              child: const Text("Volver", style: TextStyle(color: _textSec, fontWeight: FontWeight.w700)),
            ),
          ]),
        ]))));
  }

  Widget _buildEstadoVacio(String titulo, String subtitulo, IconData icono) {
    // SingleChildScrollView garantiza que nunca haya overflow vertical
    // sin importar el tamaño de pantalla o cuánto header haya arriba
    return SingleChildScrollView(
      physics: const AlwaysScrollableScrollPhysics(),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 40, horizontal: 24),
        child: Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
          Container(padding: const EdgeInsets.all(20), decoration: BoxDecoration(color: _accentSoft, shape: BoxShape.circle),
              child: Icon(icono, size: 44, color: _accent.withOpacity(0.4))),
          const SizedBox(height: 16),
          Text(titulo, style: const TextStyle(color: _textMain, fontSize: 17, fontWeight: FontWeight.w800)),
          const SizedBox(height: 6),
          Text(subtitulo, textAlign: TextAlign.center, style: const TextStyle(color: _textSec, fontSize: 13)),
        ])),
      ),
    );
  }

  // ═══════════════════════════════════════════
  // HELPERS
  // ═══════════════════════════════════════════
  String _formatDuration(Duration? d) {
    if (d == null) return "LIVE";
    String twoDigits(int n) => n.toString().padLeft(2, "0");
    if (d.inHours > 0) return "${d.inHours}:${twoDigits(d.inMinutes.remainder(60))}:${twoDigits(d.inSeconds.remainder(60))}";
    return "${d.inMinutes}:${twoDigits(d.inSeconds.remainder(60))}";
  }

  String _formatDurationShort(Duration d) {
    if (d.inHours >= 24) return "${(d.inHours / 24).toStringAsFixed(0)}d ${d.inHours % 24}h";
    if (d.inHours > 0) return "${d.inHours}h ${d.inMinutes % 60}m";
    return "${d.inMinutes}m";
  }

  String _formatBigNumber(int n) {
    if (n >= 1000000000) return "${(n / 1000000000).toStringAsFixed(1)}B";
    if (n >= 1000000) return "${(n / 1000000).toStringAsFixed(1)}M";
    if (n >= 1000) return "${(n / 1000).toStringAsFixed(1)}K";
    return "$n";
  }

  String _formatDate(DateTime? date) {
    if (date == null) return "";
    final diff = DateTime.now().difference(date);
    if (diff.inDays > 365) return "hace ${(diff.inDays / 365).floor()}a";
    if (diff.inDays > 30) return "hace ${(diff.inDays / 30).floor()}m";
    if (diff.inDays > 0) return "hace ${diff.inDays}d";
    if (diff.inHours > 0) return "hace ${diff.inHours}h";
    return "Ahora";
  }

  String _formatSubscribers(int? count) {
    if (count == null || count <= 0) return "Suscriptores ocultos";
    if (count >= 1000000000) return "${(count / 1000000000).toStringAsFixed(1)}B subs";
    if (count >= 1000000) return "${(count / 1000000).toStringAsFixed(1)}M subs";
    if (count >= 1000) return "${(count / 1000).toStringAsFixed(1)}K subs";
    return "$count subs";
  }

  void _copiarAlPortapapeles(String text) {
    Clipboard.setData(ClipboardData(text: text));
    _mostrarSnack("Enlace copiado", icon: Icons.check_circle_rounded);
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// VIDEO DETAIL SHEET — DISEÑO BLANCO MODERNO
// ═══════════════════════════════════════════════════════════════════════════

class _VideoDetailSheet extends StatefulWidget {
  final Video video;
  final MotorYoutube motor;
  final GestorDescargas gestor;
  final String channelName;

  const _VideoDetailSheet({required this.video, required this.motor, required this.gestor, required this.channelName});

  @override
  State<_VideoDetailSheet> createState() => _VideoDetailSheetState();
}

class _VideoDetailSheetState extends State<_VideoDetailSheet> {
  bool _cargandoInfo = true;
  bool _cargandoSubs = false;
  Map<String, dynamic>? _streamInfo;
  Map<String, dynamic>? _subtitulosInfo;

  // Stats enriquecidos (datos REALES de YouTube)
  int? _realViews;
  int? _realLikes;
  bool _statsEnriquecidos = false;

  static const _bg = Color(0xFFF8F9FB);
  static const _accent = Color(0xFF6366F1);
  static const _accentSoft = Color(0xFFEEF2FF);
  static const _rose = Color(0xFFF43F5E);
  static const _blue = Color(0xFF3B82F6);
  static const _green = Color(0xFF10B981);
  static const _amber = Color(0xFFF59E0B);
  static const _textMain = Color(0xFF0F172A);
  static const _textSec = Color(0xFF64748B);
  static const _textTer = Color(0xFF94A3B8);
  static const _border = Color(0xFFE2E8F0);

  @override
  void initState() {
    super.initState();
    _cargarInfoCompleta();
    _enriquecerStats(); // Obtener datos reales en paralelo
  }

  Future<void> _cargarInfoCompleta() async {
    try {
      final info = await widget.motor.obtenerInfoVideo(widget.video.url);
      if (mounted) setState(() { _streamInfo = info; _cargandoInfo = false; });
    } catch (e) {
      if (mounted) setState(() => _cargandoInfo = false);
    }
  }

  /// Obtiene views y likes REALES directamente de la API de YouTube
  Future<void> _enriquecerStats() async {
    try {
      final stats = await widget.motor.enrichVideoStats(widget.video.id.value);
      if (stats != null && mounted) {
        setState(() {
          _realViews = stats['viewCount'] as int? ?? 0;
          _realLikes = stats['likeCount'] as int? ?? 0;
          _statsEnriquecidos = true;
        });
        debugPrint("✅ Stats enriquecidos: ${_realViews} views, ${_realLikes} likes");
      }
    } catch (e) {
      debugPrint("⚠️ Error enriqueciendo stats: $e");
    }
  }

  Future<void> _cargarSubtitulos() async {
    if (_cargandoSubs) return;
    setState(() => _cargandoSubs = true);
    try {
      final subs = await widget.motor.obtenerSubtitulosCompletos(widget.video.url);
      if (mounted) {
        setState(() { _subtitulosInfo = subs; _cargandoSubs = false; });
        if (subs == null) {
          _snack("No se encontraron subtítulos", esError: true);
        } else {
          _snack("✅ ${subs['captionCount']} líneas cargadas (${subs['tipo']})");
        }
      }
    } catch (e) {
      if (mounted) { setState(() => _cargandoSubs = false); _snack("Error: $e", esError: true); }
    }
  }

  void _descargarVideo() {
    Navigator.pop(context);
    widget.gestor.procesarEnlace(widget.video.url);
  }

  void _descargarTranscripcion(String formato) async {
    if (_subtitulosInfo == null) {
      await _cargarSubtitulos();
      if (_subtitulosInfo == null) { _snack("No hay subtítulos disponibles", esError: true); return; }
    }

    String contenido;
    String ext;

    switch (formato) {
      case 'txt': contenido = _subtitulosInfo!['txt'] as String; ext = 'txt'; break;
      case 'srt': contenido = _subtitulosInfo!['srt'] as String; ext = 'srt'; break;
      case 'clean': contenido = _subtitulosInfo!['transcripcion'] as String; ext = 'txt'; break;
      default: contenido = _subtitulosInfo!['transcripcion'] as String; ext = 'txt';
    }

    final path = await widget.motor.guardarArchivoTexto(contenido, widget.video.title, ext);
    if (path != null) { _snack("✅ Guardado: ${path.split('/').last}"); } else { _snack("Error al guardar", esError: true); }
  }

  void _mostrarSelectorIdioma() {
    if (_subtitulosInfo == null || _subtitulosInfo!['availableLanguages'] == null) return;
    final idiomas = _subtitulosInfo!['availableLanguages'] as List;

    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (ctx) => Container(
        padding: const EdgeInsets.all(20),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Container(width: 40, height: 4, decoration: BoxDecoration(color: _border, borderRadius: BorderRadius.circular(2))),
          const SizedBox(height: 16),
          const Text("Elegir idioma", style: TextStyle(color: _textMain, fontSize: 18, fontWeight: FontWeight.w800)),
          const SizedBox(height: 16),
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 300),
            child: ListView.separated(
              shrinkWrap: true,
              itemCount: idiomas.length,
              separatorBuilder: (_, __) => const SizedBox(height: 8),
              itemBuilder: (ctx, i) {
                final lang = idiomas[i];
                bool isSelected = lang['code'] == _subtitulosInfo!['language'];
                bool isAuto = lang['auto'] == true;
                return GestureDetector(
                  onTap: () { Navigator.pop(ctx); _cambiarIdioma(lang); },
                  child: Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: isSelected ? _accentSoft : Colors.white,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: isSelected ? _accent.withOpacity(0.3) : _border),
                    ),
                    child: Row(children: [
                      Icon(isAuto ? Icons.auto_awesome : Icons.subtitles_rounded, color: isSelected ? _accent : _textSec, size: 20),
                      const SizedBox(width: 12),
                      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(lang['name'] ?? lang['code'] ?? '?', style: TextStyle(color: isSelected ? _accent : _textMain, fontSize: 14, fontWeight: FontWeight.w700)),
                        Text(isAuto ? "Auto-generados" : "Manuales", style: TextStyle(color: isSelected ? _accent.withOpacity(0.7) : _textSec, fontSize: 11)),
                      ])),
                      if (isSelected) const Icon(Icons.check_circle_rounded, color: _accent, size: 22),
                    ]),
                  ),
                );
              },
            ),
          ),
        ]),
      ),
    );
  }

  Future<void> _cambiarIdioma(Map<String, dynamic> lang) async {
    setState(() => _cargandoSubs = true);
    try {
      String? baseUrl = lang['baseUrl'] as String?;
      if (baseUrl != null && baseUrl.isNotEmpty) {
        final subs = await widget.motor.obtenerSubtitulosIdioma(
          widget.video.url, baseUrl, lang['code'] as String? ?? '', lang['name'] as String? ?? '',
        );
        if (subs != null && mounted) {
          subs['availableLanguages'] = _subtitulosInfo!['availableLanguages'];
          subs['tipo'] = lang['auto'] == true ? "Auto-generados" : "Manuales";
          setState(() { _subtitulosInfo = subs; _cargandoSubs = false; });
          _snack("✅ Idioma: ${lang['name'] ?? lang['code']}");
          return;
        }
      }
      setState(() { _subtitulosInfo = null; _cargandoSubs = false; });
      await _cargarSubtitulos();
    } catch (e) {
      if (mounted) { setState(() => _cargandoSubs = false); _snack("Error: $e", esError: true); }
    }
  }

  void _snack(String msg, {bool esError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      behavior: SnackBarBehavior.floating,
      backgroundColor: esError ? _rose : _green,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      content: Text(msg, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600, fontSize: 13)),
      duration: const Duration(seconds: 3),
    ));
  }

  void _copiar(String text, String label) {
    Clipboard.setData(ClipboardData(text: text));
    _snack("$label copiado al portapapeles");
  }

  @override
  Widget build(BuildContext context) {
    final v = widget.video;
    // Usar datos REALES si disponibles, sino los del objeto Video
    final views = _statsEnriquecidos ? (_realViews ?? 0) : (v.engagement.viewCount ?? 0);
    final likes = _statsEnriquecidos ? (_realLikes ?? 0) : (v.engagement.likeCount ?? 0);

    return DraggableScrollableSheet(
      initialChildSize: 0.88, minChildSize: 0.5, maxChildSize: 0.95, expand: false,
      builder: (_, controller) => Container(
        decoration: const BoxDecoration(
          color: _bg,
          borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
        ),
        child: ListView(
          controller: controller,
          padding: const EdgeInsets.symmetric(horizontal: 20),
          children: [
            Center(child: Container(margin: const EdgeInsets.only(top: 12, bottom: 16), width: 40, height: 4,
                decoration: BoxDecoration(color: _border, borderRadius: BorderRadius.circular(2)))),

            // THUMBNAIL
            Stack(children: [
              ClipRRect(borderRadius: BorderRadius.circular(20),
                  child: AspectRatio(aspectRatio: 16 / 9,
                      child: Image.network(v.thumbnails.highResUrl, fit: BoxFit.cover,
                          errorBuilder: (c, e, s) => Container(color: _accentSoft)))),
              if (v.duration != null)
                Positioned(bottom: 12, right: 12, child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    decoration: BoxDecoration(color: Colors.black.withOpacity(0.75), borderRadius: BorderRadius.circular(10)),
                    child: Text(_fmtDur(v.duration), style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 14)))),
            ]),

            const SizedBox(height: 18),
            Text(v.title, style: const TextStyle(color: _textMain, fontSize: 20, fontWeight: FontWeight.w800, height: 1.3)),
            const SizedBox(height: 10),

            // STATS
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16), border: Border.all(color: _border)),
              child: Row(children: [
                _statBadge(Icons.visibility_rounded, _fmtNum(views), "Views", _blue),
                _statBadge(Icons.thumb_up_rounded, _fmtNum(likes), "Likes", _accent),
                _statBadge(Icons.calendar_today_rounded, _fmtDate(v.uploadDate), "Fecha", _amber),
                _statBadge(Icons.person_rounded, widget.channelName.length > 12 ? '${widget.channelName.substring(0, 12)}...' : widget.channelName, "Canal", _green),
              ]),
            ),

            const SizedBox(height: 20),
            _secLabel("DESCARGAR", Icons.download_rounded),
            const SizedBox(height: 12),

            _ActionButton(icon: Icons.high_quality_rounded, label: "Descargar Vídeo",
                sublabel: _cargandoInfo ? "Obteniendo calidades..." : "Elige calidad y descarga",
                color: _accent, loading: _cargandoInfo, onTap: _descargarVideo),
            const SizedBox(height: 10),
            _ActionButton(icon: Icons.headphones_rounded, label: "Solo Audio (MP3/M4A)",
                sublabel: "Descarga solo el audio", color: _rose, onTap: _descargarVideo),

            // Calidades
            if (!_cargandoInfo && _streamInfo != null) ...[
              const SizedBox(height: 10), _buildCalidadesChips(),
            ],

            const SizedBox(height: 20),
            _secLabel("TRANSCRIPCIÓN Y SUBTÍTULOS", Icons.subtitles_rounded),
            const SizedBox(height: 12),

            if (_subtitulosInfo == null && !_cargandoSubs)
              GestureDetector(
                onTap: _cargarSubtitulos,
                child: Container(
                  padding: const EdgeInsets.all(20),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: _blue.withOpacity(0.2)),
                  ),
                  child: Column(children: [
                    Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(color: _blue.withOpacity(0.08), shape: BoxShape.circle),
                      child: const Icon(Icons.closed_caption_rounded, color: _blue, size: 32),
                    ),
                    const SizedBox(height: 16),
                    const Text("Obtener Transcripción", style: TextStyle(color: _textMain, fontSize: 18, fontWeight: FontWeight.w800)),
                    const SizedBox(height: 6),
                    const Text("Busca subtítulos manuales y auto-generados", style: TextStyle(color: _textSec, fontSize: 12)),
                    const SizedBox(height: 16),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
                      decoration: BoxDecoration(color: _accent, borderRadius: BorderRadius.circular(14)),
                      child: const Row(mainAxisSize: MainAxisSize.min, children: [
                        Icon(Icons.search_rounded, color: Colors.white, size: 18),
                        SizedBox(width: 8),
                        Text("BUSCAR SUBTÍTULOS", style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 13)),
                      ]),
                    ),
                  ]),
                ),
              ),

            if (_cargandoSubs)
              Container(
                padding: const EdgeInsets.all(24),
                decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(20), border: Border.all(color: _border)),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  SizedBox(width: 40, height: 40, child: CircularProgressIndicator(color: _accent, strokeWidth: 3)),
                  const SizedBox(height: 16),
                  const Text("Buscando subtítulos...", style: TextStyle(color: _textMain, fontSize: 16, fontWeight: FontWeight.w700)),
                ]),
              ),

            if (_subtitulosInfo != null) ...[
              // Status
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(color: _green.withOpacity(0.06), borderRadius: BorderRadius.circular(16), border: Border.all(color: _green.withOpacity(0.2))),
                child: Row(children: [
                  Container(padding: const EdgeInsets.all(8), decoration: BoxDecoration(color: _green.withOpacity(0.12), borderRadius: BorderRadius.circular(10)),
                      child: const Icon(Icons.check_circle_rounded, color: _green, size: 22)),
                  const SizedBox(width: 12),
                  Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text("${_subtitulosInfo!['captionCount']} líneas encontradas", style: const TextStyle(color: _green, fontSize: 14, fontWeight: FontWeight.w700)),
                    Text("${_subtitulosInfo!['languageName'] ?? _subtitulosInfo!['language']} • ${_subtitulosInfo!['tipo'] ?? ''}", style: TextStyle(color: _green.withOpacity(0.7), fontSize: 11)),
                  ])),
                  if (_subtitulosInfo!['availableLanguages'] != null && (_subtitulosInfo!['availableLanguages'] as List).length > 1)
                    GestureDetector(
                      onTap: _mostrarSelectorIdioma,
                      child: Container(padding: const EdgeInsets.all(8), decoration: BoxDecoration(color: _accent.withOpacity(0.08), borderRadius: BorderRadius.circular(10)),
                          child: const Icon(Icons.translate_rounded, color: _accent, size: 20)),
                    ),
                ]),
              ),
              const SizedBox(height: 12),

              // Idiomas chips
              if (_subtitulosInfo!['availableLanguages'] != null && (_subtitulosInfo!['availableLanguages'] as List).length > 1) ...[
                SizedBox(height: 36, child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    itemCount: (_subtitulosInfo!['availableLanguages'] as List).length,
                    separatorBuilder: (_, __) => const SizedBox(width: 8),
                    itemBuilder: (ctx, i) {
                      final lang = (_subtitulosInfo!['availableLanguages'] as List)[i];
                      bool isSelected = lang['code'] == _subtitulosInfo!['language'];
                      return GestureDetector(
                        onTap: isSelected ? null : () => _cambiarIdioma(lang),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                          decoration: BoxDecoration(color: isSelected ? _accent : Colors.white, borderRadius: BorderRadius.circular(10),
                              border: Border.all(color: isSelected ? _accent : _border)),
                          child: Text(lang['name'] ?? lang['code'] ?? '?', style: TextStyle(color: isSelected ? Colors.white : _textSec, fontSize: 11, fontWeight: FontWeight.w700)),
                        ),
                      );
                    })),
                const SizedBox(height: 14),
              ],

              // Download buttons
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(20), border: Border.all(color: _border)),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const Text("GUARDAR COMO", style: TextStyle(color: _textSec, fontSize: 11, fontWeight: FontWeight.w700, letterSpacing: 1)),
                  const SizedBox(height: 14),
                  Row(children: [
                    Expanded(child: _DownloadFormatBtn(icon: Icons.text_snippet_rounded, label: "TXT", sublabel: "Timestamps", color: _blue, onTap: () => _descargarTranscripcion('txt'))),
                    const SizedBox(width: 10),
                    Expanded(child: _DownloadFormatBtn(icon: Icons.closed_caption_rounded, label: "SRT", sublabel: "Subtítulos", color: _amber, onTap: () => _descargarTranscripcion('srt'))),
                  ]),
                  const SizedBox(height: 10),
                  Row(children: [
                    Expanded(child: _DownloadFormatBtn(icon: Icons.article_rounded, label: "Limpio", sublabel: "Sin timestamps", color: _green, onTap: () => _descargarTranscripcion('clean'))),
                    const SizedBox(width: 10),
                    Expanded(child: _DownloadFormatBtn(icon: Icons.copy_all_rounded, label: "Copiar", sublabel: "Portapapeles", color: _accent, onTap: () => _copiar(_subtitulosInfo!['transcripcion'], "Transcripción"))),
                  ]),
                ]),
              ),
              const SizedBox(height: 12),

              // Preview
              Container(
                height: 160, padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16), border: Border.all(color: _border)),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                    const Icon(Icons.preview_rounded, size: 16, color: _textSec),
                    const SizedBox(width: 6),
                    const Text("Vista previa", style: TextStyle(color: _textSec, fontSize: 11, fontWeight: FontWeight.w700)),
                    const Spacer(),
                    GestureDetector(
                      onTap: () => _copiar(_subtitulosInfo!['transcripcion'], "Transcripción completa"),
                      child: const Row(children: [Icon(Icons.copy_rounded, size: 14, color: _accent), SizedBox(width: 4),
                        Text("Copiar todo", style: TextStyle(color: _accent, fontSize: 11, fontWeight: FontWeight.w700))]),
                    ),
                  ]),
                  const SizedBox(height: 8),
                  Expanded(child: SingleChildScrollView(
                      child: Text(_subtitulosInfo!['transcripcion'] as String? ?? '', style: const TextStyle(color: _textSec, fontSize: 12, height: 1.5)))),
                ]),
              ),
            ],

            // Copiar info del vídeo
            const SizedBox(height: 20),
            _secLabel("INFORMACIÓN", Icons.info_outline_rounded),
            const SizedBox(height: 12),

            _ActionButton(icon: Icons.link_rounded, label: "Copiar Enlace",
                sublabel: v.url, color: _blue, compact: true, onTap: () => _copiar(v.url, "Enlace")),
            const SizedBox(height: 8),
            _ActionButton(icon: Icons.title_rounded, label: "Copiar Título",
                sublabel: v.title, color: _green, compact: true, onTap: () => _copiar(v.title, "Título")),
            if (v.description.isNotEmpty) ...[
              const SizedBox(height: 8),
              _ActionButton(icon: Icons.description_rounded, label: "Copiar Descripción",
                  sublabel: v.description.length > 50 ? '${v.description.substring(0, 50)}...' : v.description,
                  color: _amber, compact: true, onTap: () => _copiar(v.description, "Descripción")),
            ],

            const SizedBox(height: 40),
          ],
        ),
      ),
    );
  }

  Widget _buildCalidadesChips() {
    if (_streamInfo == null) return const SizedBox.shrink();
    final calidades = _streamInfo!['calidades'] as List<StreamInfo>? ?? [];
    if (calidades.isEmpty) return const SizedBox.shrink();

    Set<String> shown = {};
    return Wrap(spacing: 8, runSpacing: 8, children: calidades.where((s) {
      String label = (s is VideoStreamInfo) ? '${s.videoResolution.height}p' : (s is MuxedStreamInfo) ? '${s.videoResolution.height}p' : '';
      if (shown.contains(label)) return false;
      shown.add(label);
      return true;
    }).take(6).map((s) {
      String label = (s is VideoStreamInfo) ? '${s.videoResolution.height}p' : (s is MuxedStreamInfo) ? '${s.videoResolution.height}p' : '?';
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(color: _accentSoft, borderRadius: BorderRadius.circular(8), border: Border.all(color: _accent.withOpacity(0.2))),
        child: Text(label, style: const TextStyle(color: _accent, fontWeight: FontWeight.w700, fontSize: 12)),
      );
    }).toList());
  }

  Widget _secLabel(String label, IconData icon) {
    return Row(children: [
      Icon(icon, size: 18, color: _accent),
      const SizedBox(width: 8),
      Text(label, style: const TextStyle(color: _textMain, fontSize: 13, fontWeight: FontWeight.w800, letterSpacing: 0.5)),
    ]);
  }

  Widget _statBadge(IconData icon, String value, String label, Color color) {
    return Expanded(child: Column(mainAxisSize: MainAxisSize.min, children: [
      Icon(icon, size: 16, color: color),
      const SizedBox(height: 4),
      Text(value, style: const TextStyle(color: _textMain, fontWeight: FontWeight.w800, fontSize: 13)),
      Text(label, style: const TextStyle(color: _textSec, fontSize: 10)),
    ]));
  }

  String _fmtDur(Duration? d) {
    if (d == null) return "LIVE";
    if (d.inHours > 0) return "${d.inHours}:${(d.inMinutes % 60).toString().padLeft(2, '0')}:${(d.inSeconds % 60).toString().padLeft(2, '0')}";
    return "${d.inMinutes}:${(d.inSeconds % 60).toString().padLeft(2, '0')}";
  }
  String _fmtNum(int n) {
    if (n >= 1000000) return "${(n / 1000000).toStringAsFixed(1)}M";
    if (n >= 1000) return "${(n / 1000).toStringAsFixed(1)}K";
    return "$n";
  }
  String _fmtDate(DateTime? d) {
    if (d == null) return "--";
    return "${d.day}/${d.month}/${d.year}";
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// WIDGETS AUXILIARES MODERNOS
// ═══════════════════════════════════════════════════════════════════════════

class _QuickActionCard extends StatelessWidget {
  final IconData icon;
  final String label;
  final String count;
  final List<Color> gradient;
  final VoidCallback onTap;
  final bool wide;

  const _QuickActionCard({required this.icon, required this.label, required this.count, required this.gradient, required this.onTap, this.wide = false});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: wide ? 165 : 130, margin: const EdgeInsets.only(right: 12),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          gradient: LinearGradient(colors: gradient, begin: Alignment.topLeft, end: Alignment.bottomRight),
          borderRadius: BorderRadius.circular(18),
          boxShadow: [BoxShadow(color: gradient.first.withOpacity(0.25), blurRadius: 16, offset: const Offset(0, 6))],
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
          Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
            Icon(icon, color: Colors.white, size: wide ? 26 : 22),
            Text(count, style: TextStyle(color: Colors.white70, fontSize: wide ? 14 : 12, fontWeight: FontWeight.w800)),
          ]),
          const SizedBox(height: 8),
          Text(label, style: TextStyle(color: Colors.white, fontSize: wide ? 14 : 12, fontWeight: FontWeight.w700)),
        ]),
      ),
    );
  }
}

class _MiniStat extends StatelessWidget {
  final IconData icon; final String value; final String label; final Color color;
  const _MiniStat({required this.icon, required this.value, required this.label, required this.color});

  @override
  Widget build(BuildContext context) {
    return Expanded(child: Column(mainAxisSize: MainAxisSize.min, children: [
      Icon(icon, size: 16, color: color),
      const SizedBox(height: 4),
      Text(value, style: const TextStyle(color: Color(0xFF0F172A), fontWeight: FontWeight.w800, fontSize: 14)),
      Text(label, style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 9, fontWeight: FontWeight.w600)),
    ]));
  }
}

class _InsightHighlight extends StatelessWidget {
  final IconData icon; final String label; final String title; final String value; final Color color; final VoidCallback onTap;
  const _InsightHighlight({required this.icon, required this.label, required this.title, required this.value, required this.color, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(color: color.withOpacity(0.05), borderRadius: BorderRadius.circular(14), border: Border.all(color: color.withOpacity(0.15))),
        child: Row(children: [
          Container(padding: const EdgeInsets.all(8), decoration: BoxDecoration(color: color.withOpacity(0.1), borderRadius: BorderRadius.circular(10)),
              child: Icon(icon, color: color, size: 18)),
          const SizedBox(width: 12),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(label, style: TextStyle(color: color, fontSize: 9, fontWeight: FontWeight.w800, letterSpacing: 1)),
            const SizedBox(height: 2),
            Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Color(0xFF0F172A), fontSize: 13, fontWeight: FontWeight.w700)),
          ])),
          Text(value, style: TextStyle(color: color, fontSize: 12, fontWeight: FontWeight.w700)),
          const SizedBox(width: 6),
          Icon(Icons.arrow_forward_ios_rounded, size: 14, color: color.withOpacity(0.5)),
        ]),
      ),
    );
  }
}

class _ToolCard extends StatelessWidget {
  final IconData icon; final String title; final String description; final Color color; final List<String> tags; final VoidCallback onTap;
  const _ToolCard({required this.icon, required this.title, required this.description, required this.color, required this.tags, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(
          color: Colors.white, borderRadius: BorderRadius.circular(20),
          border: Border.all(color: const Color(0xFFE2E8F0)),
          boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.03), blurRadius: 16, offset: const Offset(0, 4))],
        ),
        child: Row(children: [
          Container(padding: const EdgeInsets.all(14), decoration: BoxDecoration(color: color.withOpacity(0.08), borderRadius: BorderRadius.circular(16)),
              child: Icon(icon, color: color, size: 26)),
          const SizedBox(width: 16),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: const TextStyle(color: Color(0xFF0F172A), fontSize: 15, fontWeight: FontWeight.w800)),
            const SizedBox(height: 4),
            Text(description, style: const TextStyle(color: Color(0xFF64748B), fontSize: 12, height: 1.3)),
            const SizedBox(height: 8),
            Wrap(spacing: 6, children: tags.map((t) => Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(color: color.withOpacity(0.08), borderRadius: BorderRadius.circular(6)),
              child: Text(t, style: TextStyle(color: color, fontSize: 10, fontWeight: FontWeight.w700)),
            )).toList()),
          ])),
          Icon(Icons.arrow_forward_ios_rounded, color: color.withOpacity(0.4), size: 18),
        ]),
      ),
    );
  }
}

class _ActionButton extends StatelessWidget {
  final IconData icon; final String label; final String sublabel; final Color color; final VoidCallback onTap; final bool loading; final bool compact;
  const _ActionButton({required this.icon, required this.label, required this.sublabel, required this.color, required this.onTap, this.loading = false, this.compact = false});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: loading ? null : onTap,
      child: Container(
        padding: EdgeInsets.all(compact ? 12 : 16),
        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16), border: Border.all(color: const Color(0xFFE2E8F0)),
            boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.02), blurRadius: 8, offset: const Offset(0, 2))]),
        child: Row(children: [
          Container(padding: EdgeInsets.all(compact ? 8 : 12), decoration: BoxDecoration(color: color.withOpacity(0.08), borderRadius: BorderRadius.circular(compact ? 10 : 14)),
              child: loading ? SizedBox(width: compact ? 18 : 22, height: compact ? 18 : 22, child: CircularProgressIndicator(color: color, strokeWidth: 2))
                  : Icon(icon, color: color, size: compact ? 18 : 22)),
          SizedBox(width: compact ? 10 : 14),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(label, style: TextStyle(color: const Color(0xFF0F172A), fontWeight: FontWeight.w700, fontSize: compact ? 12 : 14)),
            Text(sublabel, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: const Color(0xFF94A3B8), fontSize: compact ? 10 : 11)),
          ])),
          Icon(Icons.arrow_forward_ios_rounded, color: color.withOpacity(0.4), size: 16),
        ]),
      ),
    );
  }
}

class _DownloadFormatBtn extends StatelessWidget {
  final IconData icon; final String label; final String sublabel; final Color color; final VoidCallback onTap;
  const _DownloadFormatBtn({required this.icon, required this.label, required this.sublabel, required this.color, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 12),
        decoration: BoxDecoration(color: color.withOpacity(0.06), borderRadius: BorderRadius.circular(14), border: Border.all(color: color.withOpacity(0.15))),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Container(padding: const EdgeInsets.all(10), decoration: BoxDecoration(color: color.withOpacity(0.1), borderRadius: BorderRadius.circular(12)),
              child: Icon(icon, color: color, size: 22)),
          const SizedBox(height: 8),
          Text(label, style: const TextStyle(color: Color(0xFF0F172A), fontWeight: FontWeight.w700, fontSize: 13)),
          const SizedBox(height: 2),
          Text(sublabel, style: TextStyle(color: color.withOpacity(0.7), fontSize: 10)),
        ]),
      ),
    );
  }
}

class _InfoTag extends StatelessWidget {
  final IconData icon; final String label; final Color color;
  const _InfoTag({required this.icon, required this.label, required this.color});

  @override
  Widget build(BuildContext context) {
    return Row(mainAxisSize: MainAxisSize.min, children: [
      Icon(icon, size: 13, color: color.withOpacity(0.7)),
      const SizedBox(width: 4),
      Text(label, style: TextStyle(color: color.withOpacity(0.8), fontSize: 11, fontWeight: FontWeight.w600)),
    ]);
  }
}

class _ModernIconButton extends StatelessWidget {
  final IconData icon; final VoidCallback onTap; final bool active;
  const _ModernIconButton({required this.icon, required this.onTap, this.active = false});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 40, height: 40,
        decoration: BoxDecoration(
          color: active ? const Color(0xFFEEF2FF) : Colors.white.withOpacity(0.8),
          shape: BoxShape.circle,
          border: Border.all(color: active ? const Color(0xFF6366F1).withOpacity(0.3) : const Color(0xFFE2E8F0)),
          boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.04), blurRadius: 8)],
        ),
        child: Icon(icon, color: active ? const Color(0xFF6366F1) : const Color(0xFF0F172A), size: 20),
      ),
    );
  }
}

class _ModernPill extends StatelessWidget {
  final String label; final IconData icon; final bool active; final Color color; final VoidCallback onTap;
  const _ModernPill({required this.label, required this.icon, required this.active, required this.color, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 250),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: active ? color.withOpacity(0.1) : Colors.white,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: active ? color.withOpacity(0.3) : const Color(0xFFE2E8F0)),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, size: 14, color: active ? color : const Color(0xFF94A3B8)),
          const SizedBox(width: 4),
          Text(label, style: TextStyle(color: active ? color : const Color(0xFF94A3B8), fontSize: 11, fontWeight: FontWeight.w700)),
        ]),
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// PREMIUM FILTER WIDGETS
// ═══════════════════════════════════════════════════════════════════════════

enum _ChipType { filter, action }

/// Chip individual para uso en modo selección
class _FilterChip extends StatelessWidget {
  final String label; final IconData icon; final bool active; final _ChipType type; final VoidCallback onTap;
  const _FilterChip({required this.label, required this.icon, required this.active, required this.type, required this.onTap});

  @override
  Widget build(BuildContext context) {
    const accent = Color(0xFF6366F1);
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: active ? accent.withOpacity(0.12) : Colors.white,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: active ? accent.withOpacity(0.4) : const Color(0xFFE2E8F0)),
          boxShadow: active ? [BoxShadow(color: accent.withOpacity(0.08), blurRadius: 6)] : [],
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, size: 13, color: active ? accent : const Color(0xFF94A3B8)),
          const SizedBox(width: 4),
          Text(label, style: TextStyle(color: active ? accent : const Color(0xFF64748B), fontSize: 11, fontWeight: active ? FontWeight.w800 : FontWeight.w600)),
        ]),
      ),
    );
  }
}

/// Segment chip dentro de contenedor agrupado (estilo iOS segmented control)
class _SegmentChip extends StatelessWidget {
  final String label; final IconData icon; final bool active; final bool isSort; final VoidCallback onTap;
  const _SegmentChip({required this.label, required this.icon, required this.active, this.isSort = false, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final activeColor = isSort ? const Color(0xFF6366F1) : const Color(0xFFF59E0B);
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeOutCubic,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: active ? activeColor.withOpacity(0.12) : Colors.transparent,
          borderRadius: BorderRadius.circular(9),
          boxShadow: active ? [BoxShadow(color: activeColor.withOpacity(0.08), blurRadius: 4)] : [],
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, size: 12, color: active ? activeColor : const Color(0xFF94A3B8)),
          const SizedBox(width: 4),
          Text(label, style: TextStyle(
              color: active ? activeColor : const Color(0xFF94A3B8),
              fontSize: 10.5, fontWeight: active ? FontWeight.w800 : FontWeight.w600, letterSpacing: 0.1)),
        ]),
      ),
    );
  }
}

/// Botón de acción dentro de la tarjeta de vídeo
class _CardActionBtn extends StatelessWidget {
  final IconData icon; final String label; final Color color; final VoidCallback onTap;
  const _CardActionBtn({required this.icon, required this.label, required this.color, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Expanded(child: GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 6),
        margin: const EdgeInsets.symmetric(horizontal: 3),
        decoration: BoxDecoration(
          color: color.withOpacity(0.06),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(mainAxisAlignment: MainAxisAlignment.center, mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, size: 14, color: color.withOpacity(0.75)),
          const SizedBox(width: 5),
          Text(label, style: TextStyle(color: color.withOpacity(0.85), fontSize: 10.5, fontWeight: FontWeight.w700)),
        ]),
      ),
    ));
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// SLIVER DELEGATE
// ═══════════════════════════════════════════════════════════════════════════

class _SliverAppBarDelegate extends SliverPersistentHeaderDelegate {
  final double minHeight; final double maxHeight; final Widget child;
  _SliverAppBarDelegate({required this.minHeight, required this.maxHeight, required this.child});
  @override double get minExtent => minHeight;
  @override double get maxExtent => maxHeight;
  @override Widget build(BuildContext context, double shrinkOffset, bool overlapsContent) => SizedBox.expand(child: child);
  @override bool shouldRebuild(_SliverAppBarDelegate old) => maxHeight != old.maxHeight || minHeight != old.minHeight || child != old.child;
}

// ═══════════════════════════════════════════════════════════════════════════
// ENUMS
// ═══════════════════════════════════════════════════════════════════════════

enum _OrdenVideo {
  recientes(label: "Recientes", icono: Icons.schedule_rounded),
  antiguos(label: "Antiguos", icono: Icons.history_rounded),
  masVistos(label: "Más vistos", icono: Icons.trending_up_rounded),
  menosVistos(label: "Menos vistos", icono: Icons.trending_down_rounded),
  masLargos(label: "Más largos", icono: Icons.timer_rounded),
  masCortos(label: "Más cortos", icono: Icons.timelapse_rounded);

  final String label;
  final IconData icono;
  const _OrdenVideo({required this.label, required this.icono});
}

enum _FiltroTipo {
  todos(label: "Todos", icono: Icons.all_inclusive_rounded),
  soloLargos(label: "+10 min", icono: Icons.movie_rounded),
  soloCortos(label: "-10 min", icono: Icons.short_text_rounded),
  soloShorts(label: "Shorts", icono: Icons.electric_bolt_rounded);

  final String label;
  final IconData icono;
  const _FiltroTipo({required this.label, required this.icono});
}

// ═══════════════════════════════════════════════════════════════════════════
// DIÁLOGOS — DISEÑO BLANCO MODERNO
// ═══════════════════════════════════════════════════════════════════════════

class _DialogoConfiguracionBatch extends StatefulWidget {
  final int cantidad;
  final Function(String) onConfirmar;
  const _DialogoConfiguracionBatch({required this.cantidad, required this.onConfirmar});

  @override
  State<_DialogoConfiguracionBatch> createState() => _DialogoConfiguracionBatchState();
}

class _DialogoConfiguracionBatchState extends State<_DialogoConfiguracionBatch> {
  String _selectedQuality = "1080p";

  @override
  void initState() {
    super.initState();
    _cargarPreferencia();
  }

  Future<void> _cargarPreferencia() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString('batch_quality_pref');
    if (saved != null && mounted) setState(() => _selectedQuality = saved);
  }

  Future<void> _guardarYConfirmar() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('batch_quality_pref', _selectedQuality);
    widget.onConfirmar(_selectedQuality);
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(color: const Color(0xFFEEF2FF), shape: BoxShape.circle),
            child: const Icon(Icons.rocket_launch_rounded, size: 36, color: Color(0xFF6366F1)),
          ),
          const SizedBox(height: 18),
          const Text("Descarga Masiva", style: TextStyle(color: Color(0xFF0F172A), fontSize: 20, fontWeight: FontWeight.w800)),
          const SizedBox(height: 8),
          Text("${widget.cantidad} videos serán descargados", textAlign: TextAlign.center, style: const TextStyle(color: Color(0xFF64748B), fontSize: 14)),
          const SizedBox(height: 22),
          const Align(alignment: Alignment.centerLeft,
              child: Text("Calidad:", style: TextStyle(color: Color(0xFF64748B), fontSize: 12, fontWeight: FontWeight.w700))),
          const SizedBox(height: 10),
          Wrap(spacing: 8, runSpacing: 8,
              children: ["4K", "1080p", "720p", "480p", "Audio"].map((q) {
                bool sel = _selectedQuality == q;
                return GestureDetector(
                  onTap: () => setState(() => _selectedQuality = q),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 200),
                    padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
                    decoration: BoxDecoration(
                        color: sel ? const Color(0xFF6366F1) : Colors.white,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: sel ? const Color(0xFF6366F1) : const Color(0xFFE2E8F0)),
                        boxShadow: sel ? [BoxShadow(color: const Color(0xFF6366F1).withOpacity(0.25), blurRadius: 8, offset: const Offset(0, 2))] : []),
                    child: Text(q, style: TextStyle(color: sel ? Colors.white : const Color(0xFF64748B), fontWeight: FontWeight.w700, fontSize: 13)),
                  ),
                );
              }).toList()),
          const SizedBox(height: 26),
          Row(children: [
            Expanded(child: OutlinedButton(
                onPressed: () => Navigator.pop(context),
                style: OutlinedButton.styleFrom(padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                    side: const BorderSide(color: Color(0xFFE2E8F0))),
                child: const Text("Cancelar", style: TextStyle(color: Color(0xFF64748B), fontWeight: FontWeight.w700)))),
            const SizedBox(width: 12),
            Expanded(child: ElevatedButton(
                onPressed: _guardarYConfirmar,
                style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF6366F1),
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                    elevation: 0),
                child: const Text("Iniciar 🚀", style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800)))),
          ]),
        ]),
      ),
    );
  }
}

class _DialogoPlaylistDetalle extends StatelessWidget {
  final String titulo;
  final List<Video> videos;
  final VoidCallback onDescargarTodos;
  final Function(Video) onDescargarUno;

  const _DialogoPlaylistDetalle({required this.titulo, required this.videos, required this.onDescargarTodos, required this.onDescargarUno});

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      child: Container(
        constraints: const BoxConstraints(maxHeight: 600),
        child: Column(children: [
          Container(
            padding: const EdgeInsets.all(20),
            decoration: const BoxDecoration(
                color: Color(0xFFF8F9FB),
                borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
                border: Border(bottom: BorderSide(color: Color(0xFFE2E8F0)))),
            child: Row(children: [
              const Icon(Icons.playlist_play_rounded, color: Color(0xFF6366F1), size: 24),
              const SizedBox(width: 12),
              Expanded(child: Text(titulo, style: const TextStyle(color: Color(0xFF0F172A), fontSize: 16, fontWeight: FontWeight.w800))),
              IconButton(onPressed: () => Navigator.pop(context), icon: const Icon(Icons.close_rounded, color: Color(0xFF94A3B8))),
            ]),
          ),
          Padding(
            padding: const EdgeInsets.all(16),
            child: ElevatedButton.icon(
                onPressed: onDescargarTodos,
                icon: const Icon(Icons.download_rounded, color: Colors.white),
                label: Text("Descargar Todo (${videos.length})", style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
                style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF6366F1), elevation: 0,
                    minimumSize: const Size(double.infinity, 50),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)))),
          ),
          Expanded(
            child: ListView.separated(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              itemCount: videos.length,
              separatorBuilder: (_, __) => const SizedBox(height: 8),
              itemBuilder: (ctx, i) {
                final v = videos[i];
                return Container(
                  decoration: BoxDecoration(color: const Color(0xFFF8F9FB), borderRadius: BorderRadius.circular(12), border: Border.all(color: const Color(0xFFE2E8F0))),
                  child: ListTile(
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    leading: ClipRRect(borderRadius: BorderRadius.circular(8),
                        child: Image.network(v.thumbnails.mediumResUrl, width: 60, height: 40, fit: BoxFit.cover,
                            errorBuilder: (c, e, s) => Container(width: 60, height: 40, color: const Color(0xFFE2E8F0)))),
                    title: Text(v.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Color(0xFF0F172A), fontSize: 13, fontWeight: FontWeight.w600)),
                    subtitle: Text(
                        "${_formatViews(v.engagement.viewCount)} views • ${v.duration != null ? '${v.duration!.inMinutes}:${(v.duration!.inSeconds % 60).toString().padLeft(2, '0')}' : ''}",
                        style: const TextStyle(fontSize: 11, color: Color(0xFF94A3B8))),
                    trailing: Container(padding: const EdgeInsets.all(6),
                        decoration: BoxDecoration(color: const Color(0xFFEEF2FF), borderRadius: BorderRadius.circular(8)),
                        child: const Icon(Icons.info_outline_rounded, color: Color(0xFF6366F1), size: 18)),
                    onTap: () => onDescargarUno(v),
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: 16),
        ]),
      ),
    );
  }
}