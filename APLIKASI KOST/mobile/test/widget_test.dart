import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:aurora_kost/core/formatters.dart';
import 'package:aurora_kost/main.dart';
import 'package:aurora_kost/widgets/room_photo_viewer.dart';

void main() {
  setUpAll(() async {
    await initializeDateFormatting('id_ID', null);
  });

  test('Formatters format Indonesian Rupiah and status labels properly', () {
    expect(Formatters.rupiah(1500000), contains('1.500.000'));
    expect(Formatters.bookingStatusLabel('WAITING_BOOKING_FEE'), 'Menunggu Booking Fee');
    expect(Formatters.roomStatusLabel('AVAILABLE'), 'Tersedia');
    expect(Formatters.weekdayName(1), 'Senin');
  });

  testWidgets('AuroraKostApp renders initial loading/root state without crashing', (tester) async {
    await tester.pumpWidget(const AuroraKostApp());
    expect(find.byType(AuroraKostApp), findsOneWidget);
  });

  testWidgets('RoomPhotoViewerDialog supports full-screen zoom in/out and switching photos', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: RoomPhotoViewerDialog(
            title: 'Kost 58 A',
            images: [
              {'url': '/storage/public/rooms/kost-58-a-depan.jpeg', 'alt_text': 'Depan'},
              {'url': '/storage/public/rooms/kost-58-a-isi-kamar.jpeg', 'alt_text': 'Isi Kamar'},
            ],
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.textContaining('Depan • 1/2'), findsOneWidget);
    expect(find.text('100%'), findsOneWidget);

    // Tap photo directly -> zooms to 220%
    await tester.tap(find.byType(InteractiveViewer).first);
    await tester.pump();
    expect(find.text('220%'), findsOneWidget);

    // Tap again -> zooms back out to 100%
    await tester.tap(find.byType(InteractiveViewer).first);
    await tester.pump();
    expect(find.text('100%'), findsOneWidget);

    // Zoom in / Zoom out buttons work explicitly
    await tester.tap(find.byIcon(Icons.zoom_in));
    await tester.pump();
    expect(find.text('150%'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.zoom_out));
    await tester.pump();
    expect(find.text('100%'), findsOneWidget);

    // Switch to photo 2 ('Isi Kamar')
    await tester.tap(find.byIcon(Icons.chevron_right));
    await tester.pumpAndSettle();
    expect(find.textContaining('Isi Kamar • 2/2'), findsOneWidget);
  });
}
