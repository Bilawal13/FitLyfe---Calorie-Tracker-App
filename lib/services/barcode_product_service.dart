import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import '../models/meal.dart';

class ScannedProduct {
  final String barcode;
  final String name;
  final String brand;
  final String? imageUrl;
  final String? servingSizeLabel;
  final double? servingGrams;
  final String group;
  final String source;

  // All base nutrition values are per 100g
  final double caloriesPer100g;
  final double proteinPer100g;
  final double carbsPer100g;
  final double fatPer100g;
  final double fiberPer100g;
  final double sodiumMgPer100g;

  const ScannedProduct({
    required this.barcode,
    required this.name,
    this.brand = '',
    this.imageUrl,
    this.servingSizeLabel,
    this.servingGrams,
    this.group = 'Snack',
    this.source = 'Open Food Facts',
    required this.caloriesPer100g,
    required this.proteinPer100g,
    required this.carbsPer100g,
    required this.fatPer100g,
    required this.fiberPer100g,
    required this.sodiumMgPer100g,
  });

  String get displayName {
    if (brand.isEmpty) return name;
    if (name.toLowerCase().contains(brand.toLowerCase())) return name;
    return '$name ($brand)';
  }

  /// Creates a scaled [Meal] adjusted for the exact [grams] entered by the user.
  Meal toMealForGrams(double grams) {
    final factor = grams / 100.0;
    final gramsLabel =
        grams % 1 == 0 ? '${grams.toInt()}g' : '${grams.toStringAsFixed(1)}g';
    return Meal(
      id: 'scan_${barcode}_${DateTime.now().millisecondsSinceEpoch}',
      name: '$displayName ($gramsLabel)',
      group: group,
      calories: double.parse((caloriesPer100g * factor).toStringAsFixed(1)),
      protein: double.parse((proteinPer100g * factor).toStringAsFixed(1)),
      carbs: double.parse((carbsPer100g * factor).toStringAsFixed(1)),
      fat: double.parse((fatPer100g * factor).toStringAsFixed(1)),
      fiber: double.parse((fiberPer100g * factor).toStringAsFixed(1)),
      sodium: double.parse((sodiumMgPer100g * factor).toStringAsFixed(1)),
    );
  }
}

class BarcodeProductService {
  static final Map<String, ScannedProduct> _cache = {};

  static const Map<String, String> _offHeaders = {
    'User-Agent': 'FitLyfeCalorieTracker/1.0 (Android; Flutter)',
    'Accept': 'application/json',
  };

  /// Parses raw scanned barcode or QR code content and returns a [ScannedProduct]
  /// if found via embedded JSON, Open Food Facts, or USDA FoodData Central.
  static Future<ScannedProduct?> lookupCode(String rawCode) async {
    final trimmed = rawCode.trim();
    if (trimmed.isEmpty) return null;

    // 1. Check if QR code directly embeds nutrition JSON
    if (trimmed.startsWith('{') && trimmed.endsWith('}')) {
      final parsed = _tryParseJsonQr(trimmed);
      if (parsed != null) return parsed;
    }

    // 2. Extract numeric barcode/GTIN from QR URLs (e.g. GS1 Digital Link) or raw barcode
    final barcode = extractBarcode(trimmed);
    if (barcode == null || barcode.isEmpty) return null;

    // Return cached product immediately if already looked up this session
    if (_cache.containsKey(barcode)) {
      return _cache[barcode];
    }

    // 3. Query Open Food Facts API v2 (free, global product database)
    final offProduct = await _lookupOpenFoodFacts(barcode);
    if (offProduct != null) {
      _cache[barcode] = offProduct;
      return offProduct;
    }

    // If GTIN-14 starts with leading '0', also try EAN-13 form
    if (barcode.length == 14 && barcode.startsWith('0')) {
      final offEan13 = await _lookupOpenFoodFacts(barcode.substring(1));
      if (offEan13 != null) {
        _cache[barcode] = offEan13;
        return offEan13;
      }
    }

    // 4. Fallback to USDA FoodData Central (great for US packaged snacks)
    final usdaProduct = await _lookupUsdaByBarcode(barcode);
    if (usdaProduct != null) {
      _cache[barcode] = usdaProduct;
      return usdaProduct;
    }

    return null;
  }

  /// Extracts a GTIN / EAN / UPC barcode from a raw barcode string or QR code URL.
  static String? extractBarcode(String raw) {
    final trimmed = raw.trim();

    // Pure digits or hyphen/space-separated digits (EAN-8, UPC-A, EAN-13, GTIN-14)
    final compactDigits = trimmed.replaceAll(RegExp(r'[\s-]'), '');
    if (RegExp(r'^\d{8,14}$').hasMatch(compactDigits)) {
      return compactDigits;
    }

    // GS1 Digital Link URL: e.g., https://example.com/01/01234567890128/...
    final gs1Match = RegExp(r'/01/(\d{8,14})').firstMatch(trimmed);
    if (gs1Match != null) {
      return gs1Match.group(1);
    }

    // Open Food Facts URL: e.g., https://world.openfoodfacts.org/product/3017620422003
    final offMatch = RegExp(r'/product/(\d{8,14})').firstMatch(trimmed);
    if (offMatch != null) {
      return offMatch.group(1);
    }

    // Generic URL query parameter like ?gtin=... or ?barcode=... or ?ean=...
    final paramMatch =
        RegExp(r'(?:gtin|barcode|ean|upc|code)=(\d{8,14})', caseSensitive: false)
            .firstMatch(trimmed);
    if (paramMatch != null) {
      return paramMatch.group(1);
    }

    // Last resort: find any 8-14 digit sequence inside the QR payload
    final digitsMatch = RegExp(r'\b(\d{8,14})\b').firstMatch(trimmed);
    if (digitsMatch != null) {
      return digitsMatch.group(1);
    }

    return null;
  }

  static ScannedProduct? _tryParseJsonQr(String rawJson) {
    try {
      final decoded = jsonDecode(rawJson);
      if (decoded is! Map<String, dynamic>) return null;

      final name = (decoded['name'] ?? decoded['product'] ?? '').toString().trim();
      final calories = _toDouble(decoded['calories'] ?? decoded['kcal']);
      if (name.isEmpty || calories <= 0) return null;

      return ScannedProduct(
        barcode: (decoded['barcode'] ?? 'qr_custom').toString(),
        name: name,
        brand: (decoded['brand'] ?? '').toString().trim(),
        servingGrams: _toNullableDouble(decoded['serving_g'] ?? decoded['grams']),
        servingSizeLabel: decoded['serving_size']?.toString(),
        group: (decoded['group'] ?? 'Snack').toString(),
        source: 'QR Label',
        caloriesPer100g: calories,
        proteinPer100g: _toDouble(decoded['protein']),
        carbsPer100g: _toDouble(decoded['carbs']),
        fatPer100g: _toDouble(decoded['fat']),
        fiberPer100g: _toDouble(decoded['fiber']),
        sodiumMgPer100g: _toDouble(decoded['sodium']),
      );
    } catch (_) {
      return null;
    }
  }

  static Future<ScannedProduct?> _lookupOpenFoodFacts(String barcode) async {
    try {
      final url = Uri.parse(
        'https://world.openfoodfacts.org/api/v2/product/$barcode.json'
        '?fields=product_name,product_name_en,generic_name,brands,'
        'image_front_small_url,image_url,serving_size,serving_quantity,'
        'categories_tags,nutriments',
      );

      final response = await http
          .get(url, headers: _offHeaders)
          .timeout(const Duration(seconds: 8));

      if (response.statusCode != 200) return null;

      final data = jsonDecode(response.body);
      if (data is! Map<String, dynamic>) return null;
      if (data['status'] != 1 || data['product'] is! Map<String, dynamic>) {
        return null;
      }

      final product = data['product'] as Map<String, dynamic>;
      final nutriments =
          (product['nutriments'] as Map<String, dynamic>?) ?? {};

      // Resolve name
      String name = (product['product_name_en'] ??
              product['product_name'] ??
              product['generic_name'] ??
              '')
          .toString()
          .trim();
      if (name.isEmpty) name = 'Packaged Food';

      final brand = (product['brands'] ?? '').toString().split(',').first.trim();
      final imageUrl =
          (product['image_front_small_url'] ?? product['image_url'])?.toString();
      final servingSizeLabel = product['serving_size']?.toString().trim();
      final servingGrams = _parseServingGrams(
        product['serving_quantity'],
        servingSizeLabel,
      );

      // Extract per-100g calories
      double kcal = _toDouble(nutriments['energy-kcal_100g']);
      if (kcal <= 0) {
        final kj = _toDouble(nutriments['energy-kj_100g']);
        if (kj > 0) {
          kcal = kj / 4.184;
        } else {
          final energy = _toDouble(nutriments['energy_100g']);
          final unit = (nutriments['energy_unit'] ?? '').toString().toLowerCase();
          if (energy > 0) {
            kcal = unit == 'kcal' ? energy : energy / 4.184;
          }
        }
      }

      final protein = _toDouble(nutriments['proteins_100g']);
      final carbs = _toDouble(nutriments['carbohydrates_100g']);
      final fat = _toDouble(nutriments['fat_100g']);
      final fiber = _toDouble(nutriments['fiber_100g']);

      // Open Food Facts stores sodium_100g in GRAMS -> convert to mg
      double sodiumMg = _toDouble(nutriments['sodium_100g']) * 1000.0;
      if (sodiumMg <= 0) {
        final saltG = _toDouble(nutriments['salt_100g']);
        if (saltG > 0) {
          sodiumMg = saltG * 400.0; // 1g salt ≈ 400mg sodium
        }
      }

      // If kcal still 0, estimate from macros (4-4-9) if macros exist
      if (kcal <= 0 && (protein > 0 || carbs > 0 || fat > 0)) {
        kcal = (protein * 4.0) + (carbs * 4.0) + (fat * 9.0);
      }

      // Infer meal group from categories
      final group = _inferGroup(product['categories_tags']);

      return ScannedProduct(
        barcode: barcode,
        name: name,
        brand: brand,
        imageUrl: (imageUrl != null && imageUrl.isNotEmpty) ? imageUrl : null,
        servingSizeLabel:
            (servingSizeLabel != null && servingSizeLabel.isNotEmpty)
                ? servingSizeLabel
                : null,
        servingGrams: servingGrams,
        group: group,
        source: 'Open Food Facts',
        caloriesPer100g: kcal,
        proteinPer100g: protein,
        carbsPer100g: carbs,
        fatPer100g: fat,
        fiberPer100g: fiber,
        sodiumMgPer100g: sodiumMg,
      );
    } catch (e) {
      debugPrint('Open Food Facts lookup error: $e');
      return null;
    }
  }

  static Future<ScannedProduct?> _lookupUsdaByBarcode(String barcode) async {
    try {
      const envKey = String.fromEnvironment('USDA_API_KEY');
      final apiKey = envKey.isNotEmpty ? envKey : 'DEMO_KEY';
      final url = Uri.parse(
        'https://api.nal.usda.gov/fdc/v1/foods/search?api_key=$apiKey',
      );

      final response = await http
          .post(
            url,
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'query': barcode,
              'pageSize': 5,
              'dataType': ['Branded'],
            }),
          )
          .timeout(const Duration(seconds: 8));

      if (response.statusCode != 200) return null;

      final data = jsonDecode(response.body);
      final List foods = data['foods'] ?? [];
      if (foods.isEmpty) return null;

      // Prefer exact gtinUpc match
      Map<String, dynamic>? best;
      for (final item in foods) {
        if (item is Map<String, dynamic>) {
          final gtin = (item['gtinUpc'] ?? '').toString().trim();
          if (gtin == barcode ||
              gtin.endsWith(barcode) ||
              barcode.endsWith(gtin)) {
            best = item;
            break;
          }
        }
      }
      best ??= foods.first as Map<String, dynamic>;

      final List nutrients = best['foodNutrients'] ?? [];
      double getNutrient(int id) {
        final match = nutrients.firstWhere(
          (n) => n['nutrientId'] == id,
          orElse: () => {'value': 0.0},
        );
        return _toDouble(match['value']);
      }

      final kcal = getNutrient(1008);
      final protein = getNutrient(1003);
      final carbs = getNutrient(1005);
      final fat = getNutrient(1004);
      final fiber = getNutrient(1079);
      final sodiumMg = getNutrient(1093);

      final rawName = (best['description'] ?? 'Packaged Product').toString();
      final brand = (best['brandOwner'] ?? best['brandName'] ?? '')
          .toString()
          .trim();
      final servingVal = _toNullableDouble(best['servingSize']);
      final servingUnit = (best['servingSizeUnit'] ?? 'g').toString().trim();

      return ScannedProduct(
        barcode: barcode,
        name: _titleCase(rawName),
        brand: brand.isNotEmpty ? _titleCase(brand) : '',
        servingSizeLabel:
            servingVal != null ? '${servingVal.toInt()} $servingUnit' : null,
        servingGrams:
            (servingVal != null && servingUnit.toLowerCase() == 'g')
                ? servingVal
                : null,
        group: (best['foodCategory'] ?? 'Snack').toString(),
        source: 'USDA FoodData Central',
        caloriesPer100g: kcal,
        proteinPer100g: protein,
        carbsPer100g: carbs,
        fatPer100g: fat,
        fiberPer100g: fiber,
        sodiumMgPer100g: sodiumMg,
      );
    } catch (e) {
      debugPrint('USDA barcode fallback error: $e');
      return null;
    }
  }

  static double _toDouble(dynamic val) {
    if (val == null) return 0.0;
    if (val is num) return val.toDouble();
    return double.tryParse(val.toString().replaceAll(',', '.')) ?? 0.0;
  }

  static double? _toNullableDouble(dynamic val) {
    if (val == null) return null;
    if (val is num) {
      final d = val.toDouble();
      return d > 0 ? d : null;
    }
    final d = double.tryParse(val.toString().replaceAll(',', '.'));
    return (d != null && d > 0) ? d : null;
  }

  static double? _parseServingGrams(dynamic quantity, String? label) {
    final q = _toNullableDouble(quantity);
    if (q != null && q > 0 && q <= 2000) return q;
    if (label != null && label.isNotEmpty) {
      final match =
          RegExp(r'(\d+(?:[.,]\d+)?)\s*(?:g|ml)\b', caseSensitive: false)
              .firstMatch(label);
      if (match != null) {
        return _toNullableDouble(match.group(1));
      }
    }
    return null;
  }

  static String _inferGroup(dynamic categoriesTags) {
    if (categoriesTags is List) {
      final joined = categoriesTags.join(' ').toLowerCase();
      if (joined.contains('beverage') ||
          joined.contains('drink') ||
          joined.contains('juice') ||
          joined.contains('soda') ||
          joined.contains('milk')) {
        return 'Drink';
      }
      if (joined.contains('breakfast') || joined.contains('cereal')) {
        return 'Breakfast';
      }
      if (joined.contains('meat') ||
          joined.contains('chicken') ||
          joined.contains('protein')) {
        return 'Protein';
      }
      if (joined.contains('fruit')) return 'Fruit';
    }
    return 'Snack';
  }

  static String _titleCase(String input) {
    return input
        .toLowerCase()
        .split(' ')
        .map((w) => w.isEmpty ? '' : '${w[0].toUpperCase()}${w.substring(1)}')
        .join(' ');
  }
}
