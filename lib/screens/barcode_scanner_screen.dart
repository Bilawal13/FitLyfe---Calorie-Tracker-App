import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:provider/provider.dart';
import '../models/meal.dart';
import '../services/barcode_product_service.dart';
import '../services/language_provider.dart';
import '../services/sound_service.dart';
import '../services/theme_provider.dart';

class BarcodeScannerScreen extends StatefulWidget {
  final Function(Meal) onLog;
  final Function(Meal) onSaveMeal;

  const BarcodeScannerScreen({
    super.key,
    required this.onLog,
    required this.onSaveMeal,
  });

  @override
  State<BarcodeScannerScreen> createState() => _BarcodeScannerScreenState();
}

class _BarcodeScannerScreenState extends State<BarcodeScannerScreen> {
  final MobileScannerController _controller = MobileScannerController(
    detectionSpeed: DetectionSpeed.normal,
    detectionTimeoutMs: 600,
    autoZoom: true,
  );

  bool _isProcessing = false;
  String? _lastScannedCode;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _handleRawCode(String rawCode) async {
    if (_isProcessing) return;
    final trimmed = rawCode.trim();
    if (trimmed.isEmpty || trimmed == _lastScannedCode) return;

    setState(() {
      _isProcessing = true;
      _lastScannedCode = trimmed;
    });

    HapticFeedback.mediumImpact();
    SoundService.playTap();
    await _controller.stop();

    final product = await BarcodeProductService.lookupCode(trimmed);

    if (!mounted) return;

    if (product == null) {
      setState(() => _isProcessing = false);
      await _showNotFoundDialog(trimmed);
      if (mounted) {
        _lastScannedCode = null;
        await _controller.start();
      }
      return;
    }

    setState(() => _isProcessing = false);

    final logged = await _showProductGramsSheet(product);
    if (!mounted) return;

    if (logged == true) {
      Navigator.pop(context);
    } else {
      _lastScannedCode = null;
      await _controller.start();
    }
  }

  Future<void> _showNotFoundDialog(String scannedValue) async {
    final themeProvider = context.read<ThemeProvider>();
    final platformDark =
        MediaQuery.of(context).platformBrightness == Brightness.dark;
    final isDark = themeProvider.mode == AppThemeMode.system
        ? platformDark
        : themeProvider.mode == AppThemeMode.dark;
    final c = AppColors(isDark, themeProvider.accent);
    final lang = context.read<LanguageProvider>();

    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: c.card,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        title: Row(
          children: [
            Icon(Icons.search_off_rounded, color: c.warning, size: 24),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                lang.t('product_not_found'),
                style: TextStyle(
                  color: c.textPrimary,
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              lang.t('product_not_found_desc'),
              style: TextStyle(color: c.textSec, fontSize: 13.5, height: 1.4),
            ),
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: c.bg2,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: c.border),
              ),
              child: Text(
                scannedValue,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: c.textMuted,
                  fontSize: 12,
                  fontFamily: 'monospace',
                ),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () {
              SoundService.playTap();
              Navigator.pop(ctx);
            },
            child: Text(
              lang.t('scan_again'),
              style: TextStyle(color: c.accent, fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _showManualEntryDialog() async {
    final themeProvider = context.read<ThemeProvider>();
    final platformDark =
        MediaQuery.of(context).platformBrightness == Brightness.dark;
    final isDark = themeProvider.mode == AppThemeMode.system
        ? platformDark
        : themeProvider.mode == AppThemeMode.dark;
    final c = AppColors(isDark, themeProvider.accent);
    final lang = context.read<LanguageProvider>();

    final codeController = TextEditingController();
    await _controller.stop();
    if (!mounted) return;

    final entered = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: c.card,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        title: Text(
          lang.t('enter_barcode_manually'),
          style: TextStyle(
            color: c.textPrimary,
            fontSize: 16,
            fontWeight: FontWeight.bold,
          ),
        ),
        content: TextField(
          controller: codeController,
          autofocus: true,
          keyboardType: TextInputType.text,
          style: TextStyle(color: c.textPrimary),
          decoration: InputDecoration(
            hintText: 'e.g. 3017620422003',
            hintStyle: TextStyle(color: c.textMuted),
            filled: true,
            fillColor: c.bg2,
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide(color: c.border),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide(color: c.border),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide(color: c.accent, width: 1.5),
            ),
          ),
          onSubmitted: (v) => Navigator.pop(ctx, v.trim()),
        ),
        actions: [
          TextButton(
            onPressed: () {
              SoundService.playTap();
              Navigator.pop(ctx);
            },
            child: Text(lang.t('cancel'), style: TextStyle(color: c.textSec)),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: c.accent,
              foregroundColor:
                  c.accentType == AppAccentColor.black && c.dark
                      ? Colors.black
                      : Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
              ),
            ),
            onPressed: () {
              SoundService.playTap();
              Navigator.pop(ctx, codeController.text.trim());
            },
            child: Text(lang.t('lookup_product')),
          ),
        ],
      ),
    );

    codeController.dispose();

    if (!mounted) return;
    if (entered != null && entered.isNotEmpty) {
      _lastScannedCode = null;
      await _handleRawCode(entered);
    } else {
      await _controller.start();
    }
  }

  Future<bool?> _showProductGramsSheet(ScannedProduct product) {
    return showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _ProductGramsSheet(
        product: product,
        onLog: widget.onLog,
        onSaveMeal: widget.onSaveMeal,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final themeProvider = context.watch<ThemeProvider>();
    final lang = context.watch<LanguageProvider>();
    final platformDark =
        MediaQuery.of(context).platformBrightness == Brightness.dark;
    final isDark = themeProvider.mode == AppThemeMode.system
        ? platformDark
        : themeProvider.mode == AppThemeMode.dark;
    final c = AppColors(isDark, themeProvider.accent);

    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        children: [
          // ── Live Camera Preview ─────────────────────────────────────────
          MobileScanner(
            controller: _controller,
            tapToFocus: true,
            onDetect: (capture) {
              if (_isProcessing) return;
              for (final barcode in capture.barcodes) {
                final val = barcode.rawValue;
                if (val != null && val.trim().isNotEmpty) {
                  _handleRawCode(val);
                  break;
                }
              }
            },
            errorBuilder: (context, error) {
              return Container(
                color: c.bg,
                padding: const EdgeInsets.all(28),
                child: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.videocam_off_rounded,
                          size: 56, color: c.textMuted),
                      const SizedBox(height: 16),
                      Text(
                        lang.t('camera_permission_needed'),
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: c.textPrimary,
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        error.errorDetails?.message ??
                            lang.t('camera_permission_desc'),
                        textAlign: TextAlign.center,
                        style: TextStyle(color: c.textSec, fontSize: 13),
                      ),
                      const SizedBox(height: 20),
                      ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: c.accent,
                          foregroundColor:
                              c.accentType == AppAccentColor.black && c.dark
                                  ? Colors.black
                                  : Colors.white,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        onPressed: _showManualEntryDialog,
                        icon: const Icon(Icons.keyboard_rounded, size: 18),
                        label: Text(lang.t('enter_barcode_manually')),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),

          // ── Viewfinder Cutout Overlay ───────────────────────────────────
          IgnorePointer(
            child: CustomPaint(
              size: MediaQuery.of(context).size,
              painter: _ScannerOverlayPainter(accentColor: c.accent),
            ),
          ),

          // ── Top Bar ─────────────────────────────────────────────────────
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              child: Row(
                children: [
                  _CircleIconBtn(
                    icon: Icons.arrow_back_rounded,
                    onTap: () {
                      SoundService.playTap();
                      Navigator.pop(context);
                    },
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      lang.t('scan_qr_barcode'),
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                        shadows: [
                          Shadow(blurRadius: 6, color: Colors.black54),
                        ],
                      ),
                    ),
                  ),
                  ValueListenableBuilder<MobileScannerState>(
                    valueListenable: _controller,
                    builder: (_, state, __) {
                      final torchOn = state.torchState == TorchState.on;
                      return _CircleIconBtn(
                        icon: torchOn
                            ? Icons.flash_on_rounded
                            : Icons.flash_off_rounded,
                        iconColor: torchOn ? Colors.amber : Colors.white,
                        onTap: () {
                          SoundService.playTap();
                          _controller.toggleTorch();
                        },
                      );
                    },
                  ),
                  const SizedBox(width: 8),
                  _CircleIconBtn(
                    icon: Icons.cameraswitch_rounded,
                    onTap: () {
                      SoundService.playTap();
                      _controller.switchCamera();
                    },
                  ),
                ],
              ),
            ),
          ),

          // ── Bottom Hint & Manual Entry ──────────────────────────────────
          Positioned(
            left: 20,
            right: 20,
            bottom: 24,
            child: SafeArea(
              top: false,
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.72),
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.14),
                  ),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        Icon(Icons.qr_code_scanner_rounded,
                            color: c.accent, size: 22),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            lang.t('scan_hint'),
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 13,
                              height: 1.35,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          foregroundColor: Colors.white,
                          side: BorderSide(
                            color: Colors.white.withValues(alpha: 0.35),
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                          padding: const EdgeInsets.symmetric(vertical: 11),
                        ),
                        onPressed: () {
                          SoundService.playTap();
                          _showManualEntryDialog();
                        },
                        icon: const Icon(Icons.keyboard_rounded, size: 18),
                        label: Text(
                          lang.t('enter_barcode_manually'),
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),

          // ── Loading Overlay ─────────────────────────────────────────────
          if (_isProcessing)
            Container(
              color: Colors.black.withValues(alpha: 0.65),
              child: Center(
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 28, vertical: 22),
                  decoration: BoxDecoration(
                    color: c.card,
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(color: c.border),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      CircularProgressIndicator(color: c.accent),
                      const SizedBox(height: 16),
                      Text(
                        lang.t('fetching_nutrition'),
                        style: TextStyle(
                          color: c.textPrimary,
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _CircleIconBtn extends StatelessWidget {
  final IconData icon;
  final Color iconColor;
  final VoidCallback onTap;

  const _CircleIconBtn({
    required this.icon,
    this.iconColor = Colors.white,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.black.withValues(alpha: 0.52),
      shape: const CircleBorder(),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Icon(icon, color: iconColor, size: 22),
        ),
      ),
    );
  }
}

class _ScannerOverlayPainter extends CustomPainter {
  final Color accentColor;

  _ScannerOverlayPainter({required this.accentColor});

  @override
  void paint(Canvas canvas, Size size) {
    final boxWidth = (size.width * 0.74).clamp(220.0, 310.0);
    final boxHeight = (boxWidth * 0.72).clamp(180.0, 250.0);
    final rect = Rect.fromCenter(
      center: Offset(size.width / 2, size.height * 0.44),
      width: boxWidth,
      height: boxHeight,
    );
    final rrect = RRect.fromRectAndRadius(rect, const Radius.circular(20));

    // Dim outer region
    final outerPath = Path()
      ..addRect(Rect.fromLTWH(0, 0, size.width, size.height));
    final cutoutPath = Path()..addRRect(rrect);
    final diffPath =
        Path.combine(PathOperation.difference, outerPath, cutoutPath);

    canvas.drawPath(
      diffPath,
      Paint()..color = Colors.black.withValues(alpha: 0.55),
    );

    // Subtle border
    canvas.drawRRect(
      rrect,
      Paint()
        ..color = Colors.white.withValues(alpha: 0.25)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5,
    );

    // Corner brackets
    final cornerPaint = Paint()
      ..color = accentColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 4
      ..strokeCap = StrokeCap.round;

    const cornerLen = 26.0;
    const r = 20.0;

    // Top-left
    canvas.drawPath(
      Path()
        ..moveTo(rect.left, rect.top + cornerLen)
        ..lineTo(rect.left, rect.top + r)
        ..quadraticBezierTo(rect.left, rect.top, rect.left + r, rect.top)
        ..lineTo(rect.left + cornerLen, rect.top),
      cornerPaint,
    );
    // Top-right
    canvas.drawPath(
      Path()
        ..moveTo(rect.right - cornerLen, rect.top)
        ..lineTo(rect.right - r, rect.top)
        ..quadraticBezierTo(rect.right, rect.top, rect.right, rect.top + r)
        ..lineTo(rect.right, rect.top + cornerLen),
      cornerPaint,
    );
    // Bottom-left
    canvas.drawPath(
      Path()
        ..moveTo(rect.left, rect.bottom - cornerLen)
        ..lineTo(rect.left, rect.bottom - r)
        ..quadraticBezierTo(rect.left, rect.bottom, rect.left + r, rect.bottom)
        ..lineTo(rect.left + cornerLen, rect.bottom),
      cornerPaint,
    );
    // Bottom-right
    canvas.drawPath(
      Path()
        ..moveTo(rect.right - cornerLen, rect.bottom)
        ..lineTo(rect.right - r, rect.bottom)
        ..quadraticBezierTo(
            rect.right, rect.bottom, rect.right, rect.bottom - r)
        ..lineTo(rect.right, rect.bottom - cornerLen),
      cornerPaint,
    );
  }

  @override
  bool shouldRepaint(covariant _ScannerOverlayPainter oldDelegate) =>
      oldDelegate.accentColor != accentColor;
}

class _ProductGramsSheet extends StatefulWidget {
  final ScannedProduct product;
  final Function(Meal) onLog;
  final Function(Meal) onSaveMeal;

  const _ProductGramsSheet({
    required this.product,
    required this.onLog,
    required this.onSaveMeal,
  });

  @override
  State<_ProductGramsSheet> createState() => _ProductGramsSheetState();
}

class _ProductGramsSheetState extends State<_ProductGramsSheet> {
  late TextEditingController _gramsController;
  late double _grams;

  @override
  void initState() {
    super.initState();
    _grams = widget.product.servingGrams ?? 100.0;
    _gramsController = TextEditingController(
      text: _grams % 1 == 0 ? _grams.toInt().toString() : _grams.toStringAsFixed(1),
    );
  }

  @override
  void dispose() {
    _gramsController.dispose();
    super.dispose();
  }

  void _setGrams(double value) {
    final clamped = value.clamp(1.0, 5000.0);
    setState(() {
      _grams = clamped;
      _gramsController.text = clamped % 1 == 0
          ? clamped.toInt().toString()
          : clamped.toStringAsFixed(1);
    });
  }

  String _fmt(double v) =>
      v % 1 == 0 ? v.toInt().toString() : v.toStringAsFixed(1);

  @override
  Widget build(BuildContext context) {
    final themeProvider = context.watch<ThemeProvider>();
    final lang = context.watch<LanguageProvider>();
    final platformDark =
        MediaQuery.of(context).platformBrightness == Brightness.dark;
    final isDark = themeProvider.mode == AppThemeMode.system
        ? platformDark
        : themeProvider.mode == AppThemeMode.dark;
    final c = AppColors(isDark, themeProvider.accent);

    final factor = _grams / 100.0;
    final adjCalories = widget.product.caloriesPer100g * factor;
    final adjProtein = widget.product.proteinPer100g * factor;
    final adjCarbs = widget.product.carbsPer100g * factor;
    final adjFat = widget.product.fatPer100g * factor;
    final adjFiber = widget.product.fiberPer100g * factor;
    final adjSodium = widget.product.sodiumMgPer100g * factor;

    final List<double> presets = <double>{
      if (widget.product.servingGrams != null) widget.product.servingGrams!,
      25.0,
      50.0,
      100.0,
      150.0,
      200.0,
    }.toList();

    final bottomInset = MediaQuery.of(context).viewInsets.bottom;

    return Container(
      decoration: BoxDecoration(
        color: c.bg2,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
      ),
      padding: EdgeInsets.fromLTRB(20, 12, 20, 20 + bottomInset),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Drag handle
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: c.border,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 16),

              // ── Product Header ──────────────────────────────────────────
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(14),
                    child: Container(
                      width: 64,
                      height: 64,
                      color: c.card,
                      child: widget.product.imageUrl != null
                          ? Image.network(
                              widget.product.imageUrl!,
                              fit: BoxFit.cover,
                              errorBuilder: (_, __, ___) => Icon(
                                Icons.fastfood_rounded,
                                color: c.accent,
                                size: 30,
                              ),
                            )
                          : Icon(
                              Icons.fastfood_rounded,
                              color: c.accent,
                              size: 30,
                            ),
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          widget.product.name,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: c.textPrimary,
                            fontSize: 16.5,
                            fontWeight: FontWeight.w700,
                            height: 1.25,
                          ),
                        ),
                        if (widget.product.brand.isNotEmpty) ...[
                          const SizedBox(height: 3),
                          Text(
                            widget.product.brand,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: c.textSec,
                              fontSize: 13,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ],
                        const SizedBox(height: 6),
                        Wrap(
                          spacing: 6,
                          runSpacing: 4,
                          children: [
                            _InfoTag(
                              text:
                                  '${_fmt(widget.product.caloriesPer100g)} kcal / 100g',
                              color: c.accent,
                            ),
                            if (widget.product.servingSizeLabel != null)
                              _InfoTag(
                                text:
                                    '${lang.t('serving')}: ${widget.product.servingSizeLabel}',
                                color: c.textSec,
                              ),
                            _InfoTag(
                              text: widget.product.source,
                              color: c.textMuted,
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 18),

              // ── Grams Input Section ─────────────────────────────────────
              Text(
                lang.t('enter_grams_prompt'),
                style: TextStyle(
                  color: c.textPrimary,
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  _StepBtn(
                    icon: Icons.remove_rounded,
                    c: c,
                    onTap: () {
                      SoundService.playTap();
                      _setGrams((_grams - 10).clamp(1, 5000));
                    },
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextField(
                      controller: _gramsController,
                      keyboardType:
                          const TextInputType.numberWithOptions(decimal: true),
                      inputFormatters: [
                        FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]')),
                      ],
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: c.textPrimary,
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                      ),
                      decoration: InputDecoration(
                        suffixText: 'g',
                        suffixStyle: TextStyle(
                          color: c.accent,
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                        ),
                        filled: true,
                        fillColor: c.card,
                        contentPadding: const EdgeInsets.symmetric(
                            horizontal: 14, vertical: 12),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(14),
                          borderSide: BorderSide(color: c.border),
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(14),
                          borderSide: BorderSide(color: c.border),
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(14),
                          borderSide: BorderSide(color: c.accent, width: 1.5),
                        ),
                      ),
                      onChanged: (val) {
                        final parsed =
                            double.tryParse(val.replaceAll(',', '.'));
                        if (parsed != null && parsed > 0) {
                          setState(() => _grams = parsed.clamp(0.1, 5000.0));
                        } else if (val.isEmpty) {
                          setState(() => _grams = 0);
                        }
                      },
                    ),
                  ),
                  const SizedBox(width: 10),
                  _StepBtn(
                    icon: Icons.add_rounded,
                    c: c,
                    onTap: () {
                      SoundService.playTap();
                      _setGrams((_grams + 10).clamp(1, 5000));
                    },
                  ),
                ],
              ),
              const SizedBox(height: 10),

              // Quick Gram Presets
              SizedBox(
                height: 34,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: presets.length,
                  separatorBuilder: (_, __) => const SizedBox(width: 8),
                  itemBuilder: (_, idx) {
                    final g = presets[idx];
                    final isServing = widget.product.servingGrams == g;
                    final selected = (_grams - g).abs() < 0.05;
                    final label = isServing
                        ? '${lang.t('serving')} (${_fmt(g)}g)'
                        : '${_fmt(g)}g';
                    return ChoiceChip(
                      label: Text(
                        label,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: selected
                              ? (c.accentType == AppAccentColor.black && c.dark
                                  ? Colors.black
                                  : Colors.white)
                              : c.textSec,
                        ),
                      ),
                      selected: selected,
                      selectedColor: c.accent,
                      backgroundColor: c.card,
                      side: BorderSide(
                          color: selected ? c.accent : c.border),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                      onSelected: (_) {
                        SoundService.playTap();
                        _setGrams(g);
                      },
                    );
                  },
                ),
              ),
              const SizedBox(height: 16),

              // ── Adjusted Nutrition Breakdown ────────────────────────────
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: c.card,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: c.border),
                ),
                child: Column(
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          lang.t('adjusted_nutrition'),
                          style: TextStyle(
                            color: c.textSec,
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        Text(
                          '${_fmt(adjCalories)} kcal',
                          style: TextStyle(
                            color: c.accent,
                            fontSize: 20,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Divider(height: 1, color: c.border),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: _MacroStat(
                            label: lang.t('protein'),
                            value: '${_fmt(adjProtein)}g',
                            color: c.accent,
                            c: c,
                          ),
                        ),
                        Expanded(
                          child: _MacroStat(
                            label: lang.t('carbs'),
                            value: '${_fmt(adjCarbs)}g',
                            color: c.warning,
                            c: c,
                          ),
                        ),
                        Expanded(
                          child: _MacroStat(
                            label: lang.t('fat'),
                            value: '${_fmt(adjFat)}g',
                            color: const Color(0xFF5CB8E8),
                            c: c,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: _MacroStat(
                            label: lang.t('fiber'),
                            value: '${_fmt(adjFiber)}g',
                            color: c.textSec,
                            c: c,
                          ),
                        ),
                        Expanded(
                          child: _MacroStat(
                            label: lang.t('sodium'),
                            value: '${adjSodium.round()}mg',
                            color: c.textSec,
                            c: c,
                          ),
                        ),
                        Expanded(
                          child: _MacroStat(
                            label: lang.t('net_carbs'),
                            value:
                                '${_fmt((adjCarbs - adjFiber).clamp(0, 9999))}g',
                            color: c.textSec,
                            c: c,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 18),

              // ── Action Buttons ──────────────────────────────────────────
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: c.textPrimary,
                        side: BorderSide(color: c.border),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                        padding: const EdgeInsets.symmetric(vertical: 14),
                      ),
                      onPressed: _grams > 0
                          ? () {
                              SoundService.playTap();
                              final meal =
                                  widget.product.toMealForGrams(_grams);
                              widget.onSaveMeal(meal);
                              widget.onLog(meal);
                              Navigator.pop(context, true);
                            }
                          : null,
                      icon: const Icon(Icons.bookmark_add_rounded, size: 18),
                      label: Text(
                        lang.t('save_and_log'),
                        style: const TextStyle(
                            fontSize: 13.5, fontWeight: FontWeight.w600),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: c.accent,
                        foregroundColor:
                            c.accentType == AppAccentColor.black && c.dark
                                ? Colors.black
                                : Colors.white,
                        elevation: 2,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                        padding: const EdgeInsets.symmetric(vertical: 14),
                      ),
                      onPressed: _grams > 0
                          ? () {
                              SoundService.playTap();
                              final meal =
                                  widget.product.toMealForGrams(_grams);
                              widget.onLog(meal);
                              Navigator.pop(context, true);
                            }
                          : null,
                      icon: const Icon(Icons.check_rounded, size: 19),
                      label: Text(
                        lang.t('log_today'),
                        style: const TextStyle(
                            fontSize: 14, fontWeight: FontWeight.w700),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _StepBtn extends StatelessWidget {
  final IconData icon;
  final AppColors c;
  final VoidCallback onTap;

  const _StepBtn({required this.icon, required this.c, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: c.card,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: c.border),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Icon(icon, color: c.textPrimary, size: 22),
        ),
      ),
    );
  }
}

class _InfoTag extends StatelessWidget {
  final String text;
  final Color color;

  const _InfoTag({required this.text, required this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        text,
        style: TextStyle(
          color: color,
          fontSize: 11,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

class _MacroStat extends StatelessWidget {
  final String label;
  final String value;
  final Color color;
  final AppColors c;

  const _MacroStat({
    required this.label,
    required this.value,
    required this.color,
    required this.c,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Text(
          value,
          style: TextStyle(
            color: color,
            fontSize: 15,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: c.textMuted,
            fontSize: 11,
          ),
        ),
      ],
    );
  }
}
