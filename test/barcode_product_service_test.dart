import 'package:flutter_test/flutter_test.dart';
import 'package:calorie_tracker/services/barcode_product_service.dart';

void main() {
  group('BarcodeProductService.extractBarcode', () {
    test('extracts standard EAN-13 and UPC-A codes', () {
      expect(BarcodeProductService.extractBarcode('3017620422003'), '3017620422003');
      expect(BarcodeProductService.extractBarcode('049000042566'), '049000042566');
    });

    test('handles spaces and hyphens in manual input', () {
      expect(BarcodeProductService.extractBarcode('301-7620-422003'), '3017620422003');
      expect(BarcodeProductService.extractBarcode(' 0490 0004 2566 '), '049000042566');
    });

    test('extracts GTIN from GS1 Digital Link QR URLs', () {
      expect(
        BarcodeProductService.extractBarcode(
          'https://example.com/01/03017620422003/10/ABC123',
        ),
        '03017620422003',
      );
    });

    test('extracts barcode from Open Food Facts QR URLs', () {
      expect(
        BarcodeProductService.extractBarcode(
          'https://world.openfoodfacts.org/product/3017620422003/nutella',
        ),
        '3017620422003',
      );
    });

    test('returns null for non-barcode text', () {
      expect(BarcodeProductService.extractBarcode('hello world'), isNull);
    });
  });

  group('ScannedProduct gram scaling & JSON QR', () {
    test('scales nutrition accurately for user-provided grams', () {
      const product = ScannedProduct(
        barcode: '3017620422003',
        name: 'Peanut Butter',
        brand: 'FitBrand',
        caloriesPer100g: 600,
        proteinPer100g: 25,
        carbsPer100g: 20,
        fatPer100g: 50,
        fiberPer100g: 8,
        sodiumMgPer100g: 400,
      );

      final meal30g = product.toMealForGrams(30);
      expect(meal30g.name, 'Peanut Butter (FitBrand) (30g)');
      expect(meal30g.calories, 180.0);
      expect(meal30g.protein, 7.5);
      expect(meal30g.carbs, 6.0);
      expect(meal30g.fat, 15.0);
      expect(meal30g.fiber, 2.4);
      expect(meal30g.sodium, 120.0);

      final meal150g = product.toMealForGrams(150);
      expect(meal150g.calories, 900.0);
      expect(meal150g.protein, 37.5);
    });

    test('parses custom JSON QR codes directly', () async {
      final product = await BarcodeProductService.lookupCode(
        '{"name":"Protein Bar","brand":"Lyfe","calories":400,"protein":30,"carbs":40,"fat":12,"fiber":6,"sodium":250,"serving_g":50}',
      );

      expect(product, isNotNull);
      expect(product!.name, 'Protein Bar');
      expect(product.servingGrams, 50.0);
      final meal = product.toMealForGrams(50);
      expect(meal.calories, 200.0);
      expect(meal.protein, 15.0);
    });
  });
}
