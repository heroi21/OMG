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
// PANTALLA CANAL — ULTRA MODERN GOD-TIER DESIGN
// Un diseño revolucionario, limpio, potente y elegante.
// ═══════════════════════════════════════════════════════════════════════════

// Funciones utilitarias de formato (Mantenidas)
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
  // ESTADO (Lógica intacta)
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
  final Set<String> _shortVideoIds = {};

  // Enriquecimiento de engagement
  final Map<String, Map<String, int>> _enrichedStats = {};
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

  // Animaciones UI
  late AnimationController _fadeCtrl;
  late Animation<double> _fadeAnim;
  late AnimationController _pulseCtrl;

  // ═══════════════════════════════════════════
  // 🎨 PALETA GOD-TIER
  // ═══════════════════════════════════════════
  static const _bg = Color(0xFFF8F9FD); // Fondo ultra limpio con tinte azul muy leve
  static const _surface = Colors.white;
  static const _primary = Color(0xFF6366F1); // Indigo vibrante
  static const _primaryDark = Color(0xFF4F46E5);
  static const _accent = Color(0xFF818CF8);
  static const _rose = Color(0xFFF43F5E);
  static const _textMain = Color(0xFF1E293B);
  static const _textSec = Color(0xFF64748B);
  static const _textTer = Color(0xFF94A3B8);
  static const _divider = Color(0xFFE2E8F0);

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

    _fadeCtrl = AnimationController(vsync: this, duration: const Duration(milliseconds: 800));
    _fadeAnim = CurvedAnimation(parent: _fadeCtrl, curve: Curves.easeOutQuart);
    _pulseCtrl = AnimationController(vsync: this, duration: const Duration(seconds: 2))..repeat(reverse: true);

    _cargarCanal();
  }

  @override
  void dispose() {
    _tabController.dispose();
    _fadeCtrl.dispose();
    _pulseCtrl.dispose();
    _buscadorCtrl.dispose();
    _uploadStream?.dispose();
    super.dispose();
  }

  // ═══════════════════════════════════════════
  // LÓGICA DE CARGA (Intacta)
  // ═══════════════════════════════════════════
  Future<void> _cargarCanal() async {
    try {
      final datos = await widget.motor.obtenerDatosCanal(widget.channelId);
      if (!mounted) return;

      if (datos != null) {
        final todosIniciales = datos['todos'] as List<Video>;
        final initialShortIds = datos['shortVideoIds'] as Set<String>?;
        if (initialShortIds != null) _shortVideoIds.addAll(initialShortIds);

        _clasificarVideos(todosIniciales);

        setState(() {
          _canal = datos['canal'] as Channel;
          _cargando = false;
        });

        _fadeCtrl.forward();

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

    int sinNuevos = 0;

    while (!_uploadStream!.isExhausted && mounted) {
      try {
        final nuevos = await _uploadStream!.fetchNext(100);
        if (nuevos.isEmpty) break;

        if (mounted) {
          _shortVideoIds.addAll(_uploadStream!.shortVideoIds);
          final antesCount = _todosLosVideos.length;
          setState(() => _clasificarVideos(nuevos));
          final nuevosReales = _todosLosVideos.length - antesCount;

          if (nuevosReales == 0) {
            sinNuevos++;
            if (sinNuevos >= 5) break;
          } else {
            sinNuevos = 0;
          }
        }
        await Future.delayed(const Duration(milliseconds: 150));
      } catch (e) {
        break;
      }
    }

    if (mounted) setState(() => _todoCargado = true);
    _enriquecerEngagementEnBackground();
  }

  Future<void> _enriquecerEngagementEnBackground() async {
    if (!mounted || _todosLosVideos.isEmpty) return;

    setState(() => _enriching = true);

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
        },
      );
    } catch (e) {
      debugPrint("⚠️ Error en enriquecimiento: $e");
    }

    if (mounted) setState(() => _enriching = false);
  }

  void _clasificarVideos(List<Video> nuevos) {
    final existingIds = _todosLosVideos.map((v) => v.id.value).toSet();
    for (var v in nuevos) {
      if (existingIds.contains(v.id.value)) continue;
      _todosLosVideos.add(v);
      if (_shortVideoIds.contains(v.id.value) || (v.duration != null && v.duration!.inSeconds > 0 && v.duration!.inSeconds <= 62)) {
        _shorts.add(v);
        _shortVideoIds.add(v.id.value);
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
  // ACCIONES (Intactas y Completas)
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
      backgroundColor: esError ? _rose : _primary,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      margin: const EdgeInsets.symmetric(horizontal: 20, vertical: 20),
      elevation: 4,
      content: Row(children: [
        Icon(icon, color: Colors.white, size: 24),
        const SizedBox(width: 14),
        Expanded(child: Text(msg, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600, fontSize: 14))),
      ]),
      duration: const Duration(seconds: 3),
    ));
  }

  // ═══════════════════════════════════════════
  // FILTROS INTELIGENTES (Intactos)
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
        final conFecha = resultado.where((v) => v.uploadDate != null).length;
        if (conFecha > resultado.length * 0.5) {
          final indexed = resultado.asMap().entries.toList();
          indexed.sort((a, b) {
            final dateA = a.value.uploadDate;
            final dateB = b.value.uploadDate;
            if (dateA != null && dateB != null) return dateB.compareTo(dateA);
            if (dateA != null) return -1;
            if (dateB != null) return 1;
            return a.key.compareTo(b.key);
          });
          resultado = indexed.map((e) => e.value).toList();
        }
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
            return b.key.compareTo(a.key);
          });
          resultado = indexed.map((e) => e.value).toList();
        } else {
          resultado = resultado.reversed.toList();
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
  // ANALYTICS (Intactos)
  // ═══════════════════════════════════════════
  int _getViews(Video v) => _enrichedStats[v.id.value]?['viewCount'] ?? v.engagement.viewCount ?? 0;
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
  // BUILD PRINCIPAL — UI REDISEÑADA
  // ═══════════════════════════════════════════
  @override
  Widget build(BuildContext context) {
    if (_cargando) return _buildCargando();
    if (_error) return _buildError();

    final screenW = MediaQuery.of(context).size.width;
    final isDesktop = screenW > 800;

    return Scaffold(
      backgroundColor: _bg,
      extendBodyBehindAppBar: true, // Para efecto inmersivo
      body: Stack(
        children: [
          // Fondo decorativo sutil
          Positioned(
            top: -100, right: -100,
            child: Container(
              width: 300, height: 300,
              decoration: BoxDecoration(color: _primary.withOpacity(0.04), shape: BoxShape.circle, filter: ImageFilter.blur(sigmaX: 80, sigmaY: 80)),
            ),
          ),

          FadeTransition(
            opacity: _fadeAnim,
            child: NestedScrollView(
              headerSliverBuilder: (ctx, innerBoxIsScrolled) => [
                _buildModernSliverAppBar(innerBoxIsScrolled),
                _buildQuickInsights(),
                _buildStickyTabBar(),
              ],
              body: NotificationListener<ScrollNotification>(
                onNotification: _onScrollNotification,
                child: TabBarView(
                  controller: _tabController,
                  children: [
                    _buildVideoListWrapper(_aplicarFiltros(_videos), false, isDesktop),
                    _buildVideoListWrapper(_aplicarFiltros(_shorts), true, isDesktop),
                    _buildListaPlaylists(isDesktop),
                    _buildToolsTab(isDesktop),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
      floatingActionButton: _modoSeleccion ? _buildFabSeleccion() : null,
    );
  }

  // ═══════════════════════════════════════════
  // SLIVER APP BAR — INMERSIVO Y ELEGANTE
  // ═══════════════════════════════════════════
  Widget _buildModernSliverAppBar(bool scrolled) {
    final screenW = MediaQuery.of(context).size.width;
    final isDesktop = screenW > 800;

    return SliverAppBar(
      expandedHeight: isDesktop ? 300 : 280,
      pinned: true,
      elevation: 0,
      backgroundColor: _bg.withOpacity(0.85),
      surfaceTintColor: Colors.transparent,
      leading: Padding(
        padding: const EdgeInsets.all(8.0),
        child: _GlassButton(icon: Icons.arrow_back_rounded, onTap: () => Navigator.pop(context)),
      ),
      actions: [
        Padding(
          padding: const EdgeInsets.all(8.0),
          child: _GlassButton(
            icon: _mostrandoBuscador ? Icons.close_rounded : Icons.search_rounded,
            active: _mostrandoBuscador,
            onTap: () => setState(() => _mostrandoBuscador = !_mostrandoBuscador),
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(right: 8.0),
          child: _GlassButton(
            icon: _modoSeleccion ? Icons.close_rounded : Icons.checklist_rtl_rounded,
            active: _modoSeleccion,
            onTap: () => setState(() { _modoSeleccion = !_modoSeleccion; if (!_modoSeleccion) _seleccionados.clear(); }),
          ),
        ),
      ],
      flexibleSpace: FlexibleSpaceBar(
        background: Stack(
          fit: StackFit.expand,
          children: [
            // Banner difuminado
            Container(
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter, end: Alignment.bottomCenter,
                  colors: [_surface, _bg],
                  stops: [0.0, 1.0],
                ),
              ),
            ),
            // Avatar y título con animación parallax
            Column(mainAxisAlignment: MainAxisAlignment.center, children: [
              const SizedBox(height: 50),
              // Avatar
              Container(
                width: 110, height: 110,
                padding: const EdgeInsets.all(4),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: Colors.white,
                  boxShadow: [
                    BoxShadow(color: _primary.withOpacity(0.15), blurRadius: 40, spreadRadius: 0, offset: const Offset(0, 10)),
                  ],
                ),
                child: ClipOval(
                  child: Image.network(_canal!.logoUrl, fit: BoxFit.cover,
                      errorBuilder: (_,__,___) => Container(color: _divider, child: const Icon(Icons.person, size: 50, color: _textTer))),
                ),
              ),
              const SizedBox(height: 16),
              // Título
              Text(
                _canal!.title,
                textAlign: TextAlign.center,
                style: const TextStyle(color: _textMain, fontSize: 26, fontWeight: FontWeight.w900, letterSpacing: -0.5),
              ),
              const SizedBox(height: 6),
              // Subtítulo con estilo chip
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                decoration: BoxDecoration(
                  color: _primary.withOpacity(0.08),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  const Icon(Icons.people_alt_rounded, size: 14, color: _primary),
                  const SizedBox(width: 6),
                  Text(_formatSubscribers(_canal!.subscribersCount),
                      style: const TextStyle(color: _primary, fontSize: 13, fontWeight: FontWeight.bold)),
                ]),
              ),
              // Buscador animado
              AnimatedContainer(
                duration: const Duration(milliseconds: 500), curve: Curves.easeOutQuint,
                height: _mostrandoBuscador ? 60 : 0,
                margin: EdgeInsets.only(top: _mostrandoBuscador ? 20 : 0),
                width: math.min(screenW * 0.9, 600),
                child: _mostrandoBuscador ? Container(
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(18),
                    boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.06), blurRadius: 30, offset: const Offset(0, 8))],
                  ),
                  child: TextField(
                    controller: _buscadorCtrl, autofocus: true,
                    style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
                    decoration: InputDecoration(
                      hintText: "Buscar en el canal...",
                      hintStyle: const TextStyle(color: _textTer),
                      border: InputBorder.none,
                      prefixIcon: const Icon(Icons.search_rounded, color: _primary),
                      contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 20),
                      suffixIcon: _busqueda.isNotEmpty ? IconButton(icon: const Icon(Icons.clear, color: _textSec), onPressed: (){_buscadorCtrl.clear(); setState(()=>_busqueda='');}) : null,
                    ),
                    onChanged: (v) => setState(() => _busqueda = v),
                  ),
                ) : null,
              ),
            ]),
          ],
        ),
      ),
    );
  }

  // ═══════════════════════════════════════════
  // QUICK INSIGHTS PANEL — DASHBOARD STYLE
  // ═══════════════════════════════════════════
  Widget _buildQuickInsights() {
    return SliverToBoxAdapter(
      child: Container(
        margin: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(24),
          boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.03), blurRadius: 20, offset: const Offset(0, 5))],
          border: Border.all(color: _divider.withOpacity(0.5)),
        ),
        child: Column(children: [
          Row(children: [
            Container(padding: const EdgeInsets.all(8), decoration: BoxDecoration(color: _primary.withOpacity(0.1), borderRadius: BorderRadius.circular(10)),
                child: const Icon(Icons.bar_chart_rounded, color: _primary, size: 20)),
            const SizedBox(width: 12),
            const Text("Estadísticas", style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16, color: _textMain)),
            const Spacer(),
            if (!_todoCargado || _enriching) SizedBox(width: 16, height: 16, child: CircularProgressIndicator(color: _primary, strokeWidth: 2)),
          ]),
          const SizedBox(height: 20),
          Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
            _StatItem(label: "Videos", value: "${_videos.length}", color: _primary, icon: Icons.videocam_rounded),
            _StatItem(label: "Shorts", value: "${_shorts.length}", color: _rose, icon: Icons.bolt_rounded),
            _StatItem(label: "Views", value: _formatBigNumber(_totalViews), color: Colors.blue, icon: Icons.visibility_rounded),
            _StatItem(label: "Likes", value: _totalLikes > 0 ? _formatBigNumber(_totalLikes) : (_enriching ? "..." : "--"), color: Colors.orange, icon: Icons.thumb_up_rounded),
          ]),
        ]),
      ),
    );
  }

  // ═══════════════════════════════════════════
  // STICKY TABS — GLASSMORPHISM
  // ═══════════════════════════════════════════
  Widget _buildStickyTabBar() {
    final bool showFilters = _tabActual < 2;
    return SliverPersistentHeader(
      pinned: true,
      delegate: _SliverAppBarDelegate(
        minHeight: showFilters ? 110 : 60,
        maxHeight: showFilters ? 110 : 60,
        child: ClipRRect(
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 15, sigmaY: 15),
            child: Container(
              color: _bg.withOpacity(0.92),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  TabBar(
                    controller: _tabController,
                    indicatorColor: _primary,
                    indicatorSize: TabBarIndicatorSize.label,
                    indicatorWeight: 3,
                    labelColor: _primary,
                    unselectedLabelColor: _textSec,
                    labelStyle: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13, letterSpacing: 0.5),
                    unselectedLabelStyle: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
                    dividerColor: Colors.transparent,
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    tabs: const [
                      Tab(text: "VIDEOS"),
                      Tab(text: "SHORTS"),
                      Tab(text: "PLAYLISTS"),
                      Tab(text: "TOOLS"),
                    ],
                  ),
                  if (showFilters) ...[
                    const SizedBox(height: 8),
                    SizedBox(
                      height: 40,
                      child: ListView(
                        scrollDirection: Axis.horizontal,
                        padding: const EdgeInsets.symmetric(horizontal: 20),
                        children: [
                          if (_modoSeleccion) ...[
                             ActionChip(
                               label: Text("Todo (${_seleccionados.length})"),
                               avatar: Icon(_seleccionados.length == (_tabActual == 0 ? _videos.length : _shorts.length) ? Icons.check_circle : Icons.circle_outlined, size: 16),
                               backgroundColor: _primary, labelStyle: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
                               onPressed: () => _seleccionarTodos(_tabActual == 0 ? _videos : _shorts),
                             ),
                             const SizedBox(width: 8),
                          ],
                          ..._FiltroTipo.values.map((f) => Padding(
                            padding: const EdgeInsets.only(right: 8),
                            child: _FilterChipModern(
                              label: f.label,
                              selected: _filtroTipo == f,
                              onTap: () => setState(() => _filtroTipo = f),
                            ),
                          )),
                          Container(width: 1, height: 20, color: _divider, margin: const EdgeInsets.symmetric(horizontal: 8)),
                          ..._OrdenVideo.values.map((o) => Padding(
                            padding: const EdgeInsets.only(right: 8),
                            child: _FilterChipModern(
                              label: o.label,
                              selected: _ordenActual == o,
                              isSort: true,
                              onTap: () => setState(() => _ordenActual = o),
                            ),
                          )),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  // ═══════════════════════════════════════════
  // LISTAS Y GRIDS
  // ═══════════════════════════════════════════
  Widget _buildVideoListWrapper(List<Video> items, bool esShorts, bool isDesktop) {
    if (items.isEmpty && !_todoCargado) {
      return SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 60),
          child: Center(child: CircularProgressIndicator(color: _primary)),
        ),
      );
    }
    if (items.isEmpty) return _buildEmptyState("Sin contenido", Icons.videocam_off_outlined);

    if (esShorts) {
      return GridView.builder(
        padding: const EdgeInsets.all(20),
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: isDesktop ? 6 : 3,
          childAspectRatio: 0.56,
          crossAxisSpacing: 16,
          mainAxisSpacing: 16,
        ),
        itemCount: items.length,
        itemBuilder: (ctx, i) => _buildShortCard(items[i], i),
      );
    }

    if (isDesktop) {
      return GridView.builder(
        padding: const EdgeInsets.all(20),
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: 3, // Desktop grid
          childAspectRatio: 0.9,
          crossAxisSpacing: 20,
          mainAxisSpacing: 20,
        ),
        itemCount: items.length + 1,
        itemBuilder: (ctx, i) {
          if (i == items.length) return _buildLoadingFooter();
          return _buildVideoCard(items[i], i);
        },
      );
    }

    return ListView.separated(
      padding: const EdgeInsets.all(20),
      itemCount: items.length + 1,
      separatorBuilder: (_,__) => const SizedBox(height: 20),
      itemBuilder: (ctx, i) {
        if (i == items.length) return _buildLoadingFooter();
        return _buildVideoCard(items[i], i);
      },
    );
  }

  Widget _buildVideoCard(Video video, int index) {
    final seleccionado = _seleccionados.contains(video.id.value);

    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0.0, end: 1.0),
      duration: Duration(milliseconds: 400 + (index % 5) * 100),
      curve: Curves.easeOutQuart,
      builder: (ctx, val, child) => Transform.translate(
        offset: Offset(0, 20 * (1 - val)),
        child: Opacity(opacity: val, child: child),
      ),
      child: GestureDetector(
        onTap: () => _modoSeleccion ? _toggleSeleccion(video.id.value) : _mostrarDetalleVideo(video),
        onLongPress: () { if (!_modoSeleccion) { setState(() { _modoSeleccion = true; _seleccionados.add(video.id.value); }); HapticFeedback.mediumImpact(); } },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: seleccionado ? _primary : Colors.transparent, width: 2),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withOpacity(0.05),
                blurRadius: 20,
                offset: const Offset(0, 8),
              )
            ],
          ),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            // Thumbnail
            Expanded(
              flex: 3,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  ClipRRect(
                    borderRadius: const BorderRadius.vertical(top: Radius.circular(18)),
                    child: Image.network(
                      video.thumbnails.maxResUrl.isNotEmpty ? video.thumbnails.maxResUrl : video.thumbnails.highResUrl,
                      fit: BoxFit.cover,
                      errorBuilder: (_,__,___) => Container(color: _divider),
                    ),
                  ),
                  if (video.duration != null)
                    Positioned(bottom: 8, right: 8, child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                      decoration: BoxDecoration(color: Colors.black.withOpacity(0.8), borderRadius: BorderRadius.circular(6)),
                      child: Text(_formatDuration(video.duration), style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.bold)),
                    )),
                  if (seleccionado)
                    Positioned(top: 10, right: 10, child: Container(
                      padding: const EdgeInsets.all(4),
                      decoration: const BoxDecoration(color: _primary, shape: BoxShape.circle),
                      child: const Icon(Icons.check, color: Colors.white, size: 16),
                    )),
                ],
              ),
            ),
            // Info
            Expanded(
              flex: 2,
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                  Text(video.title, maxLines: 2, overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14, height: 1.3, color: _textMain)),
                  Row(children: [
                    Text("${_formatViews(_getViews(video))} views", style: const TextStyle(fontSize: 12, color: _textSec)),
                    const SizedBox(width: 8),
                    Container(width: 4, height: 4, decoration: const BoxDecoration(color: _divider, shape: BoxShape.circle)),
                    const SizedBox(width: 8),
                    Text(_formatDate(video.uploadDate), style: const TextStyle(fontSize: 12, color: _textSec)),
                  ]),
                ]),
              ),
            ),
          ]),
        ),
      ),
    );
  }

  Widget _buildShortCard(Video video, int index) {
    final seleccionado = _seleccionados.contains(video.id.value);
    return GestureDetector(
      onTap: () => _modoSeleccion ? _toggleSeleccion(video.id.value) : _mostrarDetalleVideo(video),
      onLongPress: () { if (!_modoSeleccion) { setState(() { _modoSeleccion = true; _seleccionados.add(video.id.value); }); HapticFeedback.mediumImpact(); } },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(18),
          boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.08), blurRadius: 12, offset: const Offset(0, 6))],
          border: Border.all(color: seleccionado ? _primary : Colors.transparent, width: 3),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(16),
          child: Stack(
            fit: StackFit.expand,
            children: [
              Image.network(video.thumbnails.highResUrl, fit: BoxFit.cover, errorBuilder: (_,__,___) => Container(color: _divider)),
              Container(decoration: const BoxDecoration(gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Colors.transparent, Colors.black54], stops: [0.6, 1.0]))),
              Positioned(bottom: 10, left: 10, right: 10, child: Text(video.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.bold, shadows: [Shadow(color: Colors.black, blurRadius: 4)]))),
              if (seleccionado) Positioned(top: 8, right: 8, child: Container(padding: const EdgeInsets.all(4), decoration: const BoxDecoration(color: _primary, shape: BoxShape.circle), child: const Icon(Icons.check, color: Colors.white, size: 14))),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildListaPlaylists(bool isDesktop) {
    if (_cargandoPlaylists) return const Center(child: CircularProgressIndicator(color: _primary));
    if (_playlists.isEmpty) return _buildEmptyState("Sin playlists", Icons.playlist_remove_rounded);

    return ListView.separated(
      padding: const EdgeInsets.all(20),
      itemCount: _playlists.length,
      separatorBuilder: (_,__) => const SizedBox(height: 16),
      itemBuilder: (ctx, i) {
        final pl = _playlists[i];
        return GestureDetector(
          onTap: () => _descargarPlaylistCompleta(pl['id'], pl['titulo']),
          child: Container(
            height: 100,
            decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(20), boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.04), blurRadius: 16, offset: const Offset(0, 4))]),
            child: Row(children: [
              ClipRRect(
                borderRadius: const BorderRadius.horizontal(left: Radius.circular(20)),
                child: AspectRatio(aspectRatio: 16/9, child: Stack(
                  fit: StackFit.expand,
                  children: [
                    Image.network(pl['thumbnailUrl'], fit: BoxFit.cover, errorBuilder: (_,__,___) => Container(color: _divider)),
                    Container(color: Colors.black45, child: const Center(child: Icon(Icons.playlist_play_rounded, color: Colors.white, size: 32))),
                  ],
                )),
              ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.center, children: [
                    Text(pl['titulo'], maxLines: 2, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15, color: _textMain)),
                    const SizedBox(height: 4),
                    Text("${pl['conteo']} videos", style: const TextStyle(color: _primary, fontWeight: FontWeight.bold, fontSize: 12)),
                  ]),
                ),
              ),
              const Padding(padding: EdgeInsets.only(right: 16), child: Icon(Icons.arrow_forward_ios_rounded, size: 16, color: _textTer)),
            ]),
          ),
        );
      },
    );
  }

  Widget _buildToolsTab(bool isDesktop) {
    final tools = [
      _ToolItem(icon: Icons.download_rounded, title: "Descarga Masiva", desc: "Todo el contenido", color: _primary, onTap: _descargarTodoElCanal),
      _ToolItem(icon: Icons.headphones_rounded, title: "Podcast Mode", desc: "Solo audio MP3", color: _rose, onTap: _descargarSoloAudio),
      _ToolItem(icon: Icons.bolt_rounded, title: "Solo Shorts", desc: "Pack de shorts", color: Colors.orange, onTap: _descargarSoloShorts),
      _ToolItem(icon: Icons.star_rounded, title: "Top 10 Hits", desc: "Lo más visto", color: Colors.amber, onTap: _descargarTop10),
      _ToolItem(icon: Icons.content_copy_rounded, title: "Copiar Links", desc: "Portapapeles", color: Colors.teal, onTap: _copiarTodosLosLinks),
      _ToolItem(icon: Icons.analytics_outlined, title: "Exportar Data", desc: "CSV / Reporte", color: Colors.blue, onTap: _exportarResumen),
    ];

    return GridView.count(
      padding: const EdgeInsets.all(20),
      crossAxisCount: isDesktop ? 4 : 2,
      mainAxisSpacing: 16,
      crossAxisSpacing: 16,
      childAspectRatio: 1.1,
      children: tools,
    );
  }

  // ═══════════════════════════════════════════
  // FAB SELECCIÓN
  // ═══════════════════════════════════════════
  Widget _buildFabSeleccion() {
    return FloatingActionButton.extended(
      onPressed: _descargarSeleccionados,
      backgroundColor: _primary,
      icon: const Icon(Icons.download, color: Colors.white),
      label: Text("Descargar (${_seleccionados.length})", style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
    );
  }

  // ═══════════════════════════════════════════
  // AUXILIARES
  // ═══════════════════════════════════════════
  void _exportarResumen() {
    final buffer = StringBuffer();
    buffer.writeln("ANÁLISIS DE CANAL: ${_canal!.title}");
    buffer.writeln("Videos: ${_videos.length} | Shorts: ${_shorts.length}");
    buffer.writeln("Views: ${_formatBigNumber(_totalViews)}");
    Clipboard.setData(ClipboardData(text: buffer.toString()));
    _mostrarSnack("Reporte copiado", icon: Icons.analytics_rounded);
  }

  void _copiarTodosLosLinks() {
    final links = _todosLosVideos.map((v) => v.url).join('\n');
    Clipboard.setData(ClipboardData(text: links));
    _mostrarSnack("Links copiados", icon: Icons.link);
  }

  Widget _buildLoadingFooter() {
    if (_todoCargado) {
      return Padding(padding: const EdgeInsets.all(20), child: Center(child: Text("Canal completo", style: TextStyle(color: _primary.withOpacity(0.5), fontWeight: FontWeight.bold))));
    }
    return const Padding(padding: EdgeInsets.all(20), child: Center(child: CircularProgressIndicator()));
  }

  Widget _buildCargando() {
    return const Scaffold(
      backgroundColor: _bg,
      body: Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
        CircularProgressIndicator(),
        SizedBox(height: 20),
        Text("Conectando...", style: TextStyle(fontWeight: FontWeight.bold, color: _textSec)),
      ])),
    );
  }

  Widget _buildError() {
    return Scaffold(
      backgroundColor: _bg,
      body: Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
        const Icon(Icons.error_outline_rounded, size: 60, color: _rose),
        const SizedBox(height: 20),
        const Text("Error de conexión", style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
        const SizedBox(height: 20),
        ElevatedButton(onPressed: (){setState((){_cargando=true;_error=false;}); _cargarCanal();}, child: const Text("Reintentar")),
        TextButton(onPressed: ()=>Navigator.pop(context), child: const Text("Volver"))
      ])),
    );
  }

  Widget _buildEmptyState(String msg, IconData icon) {
    return Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
      Icon(icon, size: 60, color: _divider),
      const SizedBox(height: 16),
      Text(msg, style: const TextStyle(color: _textTer, fontWeight: FontWeight.bold)),
    ]));
  }

  // Helpers
  String _formatDuration(Duration? d) {
    if (d == null) return "LIVE";
    if (d.inHours > 0) return "${d.inHours}:${(d.inMinutes%60).toString().padLeft(2,'0')}:${(d.inSeconds%60).toString().padLeft(2,'0')}";
    return "${d.inMinutes}:${(d.inSeconds%60).toString().padLeft(2,'0')}";
  }
  String _formatBigNumber(int n) {
    if (n>=1000000) return "${(n/1000000).toStringAsFixed(1)}M";
    if (n>=1000) return "${(n/1000).toStringAsFixed(1)}K";
    return "$n";
  }
  String _formatDate(DateTime? d) {
    if (d==null) return "";
    final dif = DateTime.now().difference(d);
    if (dif.inDays > 365) return "${(dif.inDays/365).floor()}a";
    if (dif.inDays > 30) return "${(dif.inDays/30).floor()}m";
    return "${dif.inDays}d";
  }
  String _formatSubscribers(int? c) => c == null ? "" : _formatBigNumber(c) + " Subs";

  void _copiarAlPortapapeles(String t) {
    Clipboard.setData(ClipboardData(text: t));
    _mostrarSnack("Copiado");
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// WIDGETS UI MODERNOS
// ═══════════════════════════════════════════════════════════════════════════

class _GlassButton extends StatelessWidget {
  final IconData icon; final VoidCallback onTap; final bool active;
  const _GlassButton({required this.icon, required this.onTap, this.active=false});
  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 44, height: 44,
        decoration: BoxDecoration(
          color: active ? const Color(0xFF6366F1) : Colors.white.withOpacity(0.6),
          shape: BoxShape.circle,
          border: Border.all(color: Colors.white.withOpacity(0.5)),
          boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.05), blurRadius: 10)],
        ),
        child: Icon(icon, color: active ? Colors.white : Colors.black87, size: 22),
      ),
    );
  }
}

class _FilterChipModern extends StatelessWidget {
  final String label; final bool selected; final VoidCallback onTap; final bool isSort;
  const _FilterChipModern({required this.label, required this.selected, required this.onTap, this.isSort=false});
  @override
  Widget build(BuildContext context) {
    final color = isSort ? Colors.orange : const Color(0xFF6366F1);
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        decoration: BoxDecoration(
          color: selected ? color : Colors.transparent,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: selected ? Colors.transparent : Colors.grey.shade300),
        ),
        child: Text(label, style: TextStyle(color: selected ? Colors.white : Colors.grey.shade600, fontWeight: FontWeight.bold, fontSize: 12)),
      ),
    );
  }
}

class _StatItem extends StatelessWidget {
  final String label; final String value; final Color color; final IconData icon;
  const _StatItem({required this.label, required this.value, required this.color, required this.icon});
  @override
  Widget build(BuildContext context) {
    return Column(children: [
      Container(padding: const EdgeInsets.all(10), decoration: BoxDecoration(color: color.withOpacity(0.1), shape: BoxShape.circle), child: Icon(icon, color: color, size: 18)),
      const SizedBox(height: 8),
      Text(value, style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 15)),
      Text(label, style: const TextStyle(color: Colors.grey, fontSize: 11, fontWeight: FontWeight.w600)),
    ]);
  }
}

class _ToolItem extends StatelessWidget {
  final IconData icon; final String title; final String desc; final Color color; final VoidCallback onTap;
  const _ToolItem({required this.icon, required this.title, required this.desc, required this.color, required this.onTap});
  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(20), boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.04), blurRadius: 16)]),
        child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
          Container(padding: const EdgeInsets.all(12), decoration: BoxDecoration(color: color.withOpacity(0.1), shape: BoxShape.circle), child: Icon(icon, color: color, size: 28)),
          const SizedBox(height: 12),
          Text(title, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
          const SizedBox(height: 4),
          Text(desc, style: const TextStyle(color: Colors.grey, fontSize: 11)),
        ]),
      ),
    );
  }
}

class _SliverAppBarDelegate extends SliverPersistentHeaderDelegate {
  final double minHeight; final double maxHeight; final Widget child;
  _SliverAppBarDelegate({required this.minHeight, required this.maxHeight, required this.child});
  @override double get minExtent => minHeight;
  @override double get maxExtent => maxHeight;
  @override Widget build(BuildContext context, double shrinkOffset, bool overlapsContent) => SizedBox.expand(child: child);
  @override bool shouldRebuild(_SliverAppBarDelegate old) => maxHeight != old.maxHeight || minHeight != old.minHeight || child != old.child;
}

// ═══════════════════════════════════════════════════════════════════════════
// DETALLE SHEET REDISEÑADO (COMPLETO)
// ═══════════════════════════════════════════════════════════════════════════
class _VideoDetailSheet extends StatefulWidget {
  final Video video; final MotorYoutube motor; final GestorDescargas gestor; final String channelName;
  const _VideoDetailSheet({required this.video, required this.motor, required this.gestor, required this.channelName});
  @override State<_VideoDetailSheet> createState() => _VideoDetailSheetState();
}

class _VideoDetailSheetState extends State<_VideoDetailSheet> {
  bool _cargandoInfo = true;
  bool _cargandoSubs = false;
  Map<String, dynamic>? _streamInfo;
  Map<String, dynamic>? _subtitulosInfo;
  int? _realViews; int? _realLikes; bool _statsEnriquecidos = false;

  @override
  void initState() {
    super.initState();
    _cargarInfoCompleta();
    _enriquecerStats();
  }

  Future<void> _cargarInfoCompleta() async {
    try {
      final info = await widget.motor.obtenerInfoVideo(widget.video.url);
      if (mounted) setState(() { _streamInfo = info; _cargandoInfo = false; });
    } catch (_) { if(mounted) setState(()=>_cargandoInfo=false); }
  }

  Future<void> _enriquecerStats() async {
    try {
      final stats = await widget.motor.enrichVideoStats(widget.video.id.value);
      if (stats != null && mounted) setState(() { _realViews = stats['viewCount']; _realLikes = stats['likeCount']; _statsEnriquecidos = true; });
    } catch (_) {}
  }

  Future<void> _cargarSubtitulos() async {
    if (_cargandoSubs) return;
    setState(() => _cargandoSubs = true);
    try {
      final subs = await widget.motor.obtenerSubtitulosCompletos(widget.video.url);
      if (mounted) {
        setState(() { _subtitulosInfo = subs; _cargandoSubs = false; });
        if (subs == null) _snack("No se encontraron subtítulos", true);
      }
    } catch (e) {
      if (mounted) { setState(() => _cargandoSubs = false); _snack("Error: $e", true); }
    }
  }

  void _descargarVideo() { Navigator.pop(context); widget.gestor.procesarEnlace(widget.video.url); }

  void _descargarTranscripcion(String formato) async {
    if (_subtitulosInfo == null) {
      await _cargarSubtitulos();
      if (_subtitulosInfo == null) return;
    }
    String contenido;
    String ext;
    switch (formato) {
      case 'txt': contenido = _subtitulosInfo!['txt']; ext = 'txt'; break;
      case 'srt': contenido = _subtitulosInfo!['srt']; ext = 'srt'; break;
      default: contenido = _subtitulosInfo!['transcripcion']; ext = 'txt';
    }
    final path = await widget.motor.guardarArchivoTexto(contenido, widget.video.title, ext);
    if (path != null) _snack("Guardado: ${path.split('/').last}", false);
  }

  void _mostrarSelectorIdioma() {
    if (_subtitulosInfo == null || _subtitulosInfo!['availableLanguages'] == null) return;
    final idiomas = _subtitulosInfo!['availableLanguages'] as List;
    showModalBottomSheet(
      context: context, backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (ctx) => Column(mainAxisSize: MainAxisSize.min, children: [
        const SizedBox(height: 16), const Text("Elegir idioma", style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18)), const SizedBox(height: 16),
        Expanded(child: ListView.builder(itemCount: idiomas.length, itemBuilder: (ctx, i) => ListTile(
          title: Text(idiomas[i]['name'] ?? idiomas[i]['code']),
          onTap: (){Navigator.pop(ctx); _cambiarIdioma(idiomas[i]);},
        )))
      ]),
    );
  }

  Future<void> _cambiarIdioma(Map<String, dynamic> lang) async {
    setState(() => _cargandoSubs = true);
    try {
      String? baseUrl = lang['baseUrl'];
      if (baseUrl != null && baseUrl.isNotEmpty) {
        final subs = await widget.motor.obtenerSubtitulosIdioma(widget.video.url, baseUrl, lang['code']??'', lang['name']??'');
        if (subs != null && mounted) {
           subs['availableLanguages'] = _subtitulosInfo!['availableLanguages'];
           subs['tipo'] = lang['auto'] == true ? "Auto" : "Manual";
           setState(() { _subtitulosInfo = subs; _cargandoSubs = false; });
           return;
        }
      }
    } catch (_){}
    setState(() => _cargandoSubs = false);
  }

  void _snack(String msg, bool error) {
    if(!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg), backgroundColor: error?Colors.red:Colors.indigo));
  }

  void _copiar(String t) { Clipboard.setData(ClipboardData(text: t)); _snack("Copiado", false); }

  @override
  Widget build(BuildContext context) {
    return DraggableScrollableSheet(
      initialChildSize: 0.85, maxChildSize: 0.95, minChildSize: 0.5,
      builder: (_, ctrl) => Container(
        decoration: const BoxDecoration(color: Colors.white, borderRadius: BorderRadius.vertical(top: Radius.circular(30))),
        child: ListView(
          controller: ctrl,
          padding: const EdgeInsets.all(24),
          children: [
            Center(child: Container(width: 40, height: 4, decoration: BoxDecoration(color: Colors.grey.shade300, borderRadius: BorderRadius.circular(2)))),
            const SizedBox(height: 20),
            ClipRRect(borderRadius: BorderRadius.circular(20), child: Image.network(widget.video.thumbnails.highResUrl)),
            const SizedBox(height: 20),
            Text(widget.video.title, style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 22, height: 1.2)),
            const SizedBox(height: 20),
            Row(mainAxisAlignment: MainAxisAlignment.spaceAround, children: [
               _StatItem(label: "Views", value: _fmtNum(_statsEnriquecidos ? _realViews! : widget.video.engagement.viewCount ?? 0), color: Colors.blue, icon: Icons.visibility),
               _StatItem(label: "Likes", value: _fmtNum(_statsEnriquecidos ? _realLikes! : widget.video.engagement.likeCount ?? 0), color: Colors.red, icon: Icons.favorite),
            ]),
            const SizedBox(height: 30),
            SizedBox(
              width: double.infinity,
              height: 56,
              child: ElevatedButton.icon(
                onPressed: _descargarVideo,
                icon: const Icon(Icons.download_rounded, color: Colors.white),
                label: const Text("DESCARGAR AHORA", style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 16)),
                style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF6366F1), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)), elevation: 0),
              ),
            ),
            const SizedBox(height: 20),
            // Sección Transcripción
            const Text("Transcripción", style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18)),
            const SizedBox(height: 10),
            if (_subtitulosInfo == null && !_cargandoSubs)
               OutlinedButton.icon(onPressed: _cargarSubtitulos, icon: const Icon(Icons.subtitles), label: const Text("Cargar subtítulos")),
            if (_cargandoSubs) const Center(child: CircularProgressIndicator()),
            if (_subtitulosInfo != null) ...[
               Container(
                 padding: const EdgeInsets.all(12),
                 decoration: BoxDecoration(color: Colors.grey.shade100, borderRadius: BorderRadius.circular(12)),
                 child: Text(_subtitulosInfo!['transcripcion'] ?? '', maxLines: 5, overflow: TextOverflow.ellipsis),
               ),
               const SizedBox(height: 10),
               Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
                  TextButton(onPressed: ()=>_descargarTranscripcion('txt'), child: const Text("TXT")),
                  TextButton(onPressed: ()=>_descargarTranscripcion('srt'), child: const Text("SRT")),
                  if ((_subtitulosInfo!['availableLanguages'] as List).length > 1)
                     TextButton(onPressed: _mostrarSelectorIdioma, child: const Text("Idioma")),
               ])
            ],
            const SizedBox(height: 20),
            const Text("Info", style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18)),
            ListTile(leading: const Icon(Icons.link), title: const Text("Copiar Link"), onTap: ()=>_copiar(widget.video.url)),
            ListTile(leading: const Icon(Icons.description), title: const Text("Copiar Descripción"), onTap: ()=>_copiar(widget.video.description)),
          ],
        ),
      ),
    );
  }
  String _fmtNum(int n) => n >= 1000 ? "${(n/1000).toStringAsFixed(1)}K" : "$n";
}

// ═══════════════════════════════════════════════════════════════════════════
// DIÁLOGOS AUXILIARES (Simplificados visualmente)
// ═══════════════════════════════════════════════════════════════════════════
class _DialogoConfiguracionBatch extends StatefulWidget {
  final int cantidad; final Function(String) onConfirmar;
  const _DialogoConfiguracionBatch({required this.cantidad, required this.onConfirmar});
  @override State<_DialogoConfiguracionBatch> createState() => _DialogoConfiguracionBatchState();
}

class _DialogoConfiguracionBatchState extends State<_DialogoConfiguracionBatch> {
  String _quality = "1080p";

  @override
  void initState() {
    super.initState();
    _cargarPreferencia();
  }

  Future<void> _cargarPreferencia() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString('batch_quality_pref');
    if (saved != null && mounted) setState(() => _quality = saved);
  }

  Future<void> _guardarYConfirmar() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('batch_quality_pref', _quality);
    widget.onConfirmar(_quality);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      title: const Text("Descarga Masiva", style: TextStyle(fontWeight: FontWeight.bold)),
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        Text("Vas a descargar ${widget.cantidad} videos.", style: const TextStyle(color: Colors.grey)),
        const SizedBox(height: 20),
        Wrap(spacing: 8, children: ["1080p","720p","Audio"].map((q)=>ChoiceChip(
          label: Text(q), selected: _quality==q, onSelected: (v)=>setState(()=>_quality=q),
          selectedColor: const Color(0xFF6366F1), labelStyle: TextStyle(color: _quality==q?Colors.white:Colors.black),
        )).toList())
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text("Cancelar")),
        FilledButton(onPressed: _guardarYConfirmar, style: FilledButton.styleFrom(backgroundColor: const Color(0xFF6366F1)), child: const Text("Iniciar")),
      ],
    );
  }
}

class _DialogoPlaylistDetalle extends StatelessWidget {
  final String titulo; final List<Video> videos; final VoidCallback onDescargarTodos; final Function(Video) onDescargarUno;
  const _DialogoPlaylistDetalle({required this.titulo, required this.videos, required this.onDescargarTodos, required this.onDescargarUno});
  @override
  Widget build(BuildContext context) {
    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 500),
        child: Column(children: [
          Padding(padding: const EdgeInsets.all(20), child: Text(titulo, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 18))),
          Expanded(child: ListView.builder(itemCount: videos.length, itemBuilder: (ctx, i) => ListTile(title: Text(videos[i].title, maxLines: 1), onTap: () => onDescargarUno(videos[i])))),
          Padding(padding: const EdgeInsets.all(16), child: FilledButton(onPressed: onDescargarTodos, child: const Text("Descargar Todo"))),
        ]),
      ),
    );
  }
}

// Enums
enum _OrdenVideo { recientes(label:"Recientes",icono:Icons.schedule), antiguos(label:"Antiguos",icono:Icons.history), masVistos(label:"Populares",icono:Icons.trending_up), menosVistos(label:"Impopulares",icono:Icons.trending_down), masLargos(label:"Largos",icono:Icons.timer), masCortos(label:"Cortos",icono:Icons.timelapse); final String label; final IconData icono; const _OrdenVideo({required this.label, required this.icono}); }
enum _FiltroTipo { todos(label:"Todos",icono:Icons.all_inclusive), soloLargos(label:"+10m",icono:Icons.movie), soloCortos(label:"-10m",icono:Icons.short_text), soloShorts(label:"Shorts",icono:Icons.bolt); final String label; final IconData icono; const _FiltroTipo({required this.label, required this.icono}); }
