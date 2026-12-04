import 'dart:ui' as ui;

import 'package:file_saver/file_saver.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:qr_flutter/qr_flutter.dart';
import 'package:share_plus/share_plus.dart';

import '../../../core/api/api_client.dart';
import '../../../core/design_system/foundations/tokens.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/time/city_time.dart';
import '../application/listings.dart';
import '../domain/event.dart';

enum ListingPosterFormat {
  png('png', MimeType.png, 'image/png'),
  pdf('pdf', MimeType.pdf, 'application/pdf');

  const ListingPosterFormat(this.extension, this.mimeType, this.contentType);

  final String extension;
  final MimeType mimeType;
  final String contentType;
}

final listingPosterSaverProvider =
    Provider<Future<void> Function(ListingPosterFormat, Uint8List)>((ref) {
      return (format, bytes) async {
        const name = 'campus-poster';
        if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
          await SharePlus.instance.share(
            ShareParams(
              files: [XFile.fromData(bytes, mimeType: format.contentType)],
              fileNameOverrides: ['$name.${format.extension}'],
            ),
          );
        } else {
          await FileSaver.instance.saveAs(
            name: name,
            bytes: bytes,
            fileExtension: format.extension,
            mimeType: format.mimeType,
          );
        }
      };
    });

/// Previews the same artwork exported to PNG or to a printable A4 PDF.
class ListingPosterDialog extends ConsumerStatefulWidget {
  const ListingPosterDialog({required this.id, required this.url, super.key});

  final String id;
  final Uri url;

  @override
  ConsumerState<ListingPosterDialog> createState() => _ListingPosterState();
}

class _ListingPosterState extends ConsumerState<ListingPosterDialog> {
  final _artwork = GlobalKey();
  bool _busy = false;
  bool _failed = false;

  Future<void> _export(ListingPosterFormat format) async {
    setState(() {
      _busy = true;
      _failed = false;
    });
    try {
      final boundary =
          _artwork.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await boundary.toImage(pixelRatio: 3);
      final Uint8List png;
      try {
        final data = await image.toByteData(format: ui.ImageByteFormat.png);
        png = data!.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
      } finally {
        image.dispose();
      }
      final bytes = format == ListingPosterFormat.png
          ? png
          : await _printPdf(png);
      if (!mounted || _currentListing() == null) return;
      await ref.read(listingPosterSaverProvider)(format, bytes);
    } on Object {
      if (mounted) setState(() => _failed = true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  ListingOutput? _currentListing() =>
      _posterListing(ref.read(listingProvider(widget.id)));

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final listing = _posterListing(ref.watch(listingProvider(widget.id)));
    final android = !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
    return AlertDialog(
      title: Text(l.listingPoster),
      scrollable: true,
      content: listing == null
          ? Text(l.listingUnavailable)
          : SizedBox(
              width: 360,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  RepaintBoundary(
                    key: _artwork,
                    child: _PosterArtwork(listing: listing, url: widget.url),
                  ),
                  if (_failed) Text(l.listingPosterExportFailed),
                ],
              ),
            ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l.listingPosterClose),
        ),
        if (listing != null) ...[
          TextButton(
            onPressed: _busy ? null : () => _export(ListingPosterFormat.png),
            child: Text(
              android ? l.listingPosterSharePng : l.listingPosterSavePng,
            ),
          ),
          TextButton(
            onPressed: _busy ? null : () => _export(ListingPosterFormat.pdf),
            child: Text(
              android ? l.listingPosterSharePdf : l.listingPosterSavePdf,
            ),
          ),
        ],
      ],
    );
  }
}

ListingOutput? _posterListing(AsyncValue<ListingOutput> result) {
  final item = result.asData?.value;
  if (item == null ||
      !usesEventSignup(item.kind) ||
      item.status == ListingStatus.hidden ||
      item.status == ListingStatus.draft) {
    return null;
  }
  return item;
}

Future<Uint8List> _printPdf(Uint8List png) {
  final image = pw.MemoryImage(png);
  final document = pw.Document();
  document.addPage(
    pw.Page(
      pageFormat: PdfPageFormat.a4,
      build: (_) => pw.Center(child: pw.Image(image, fit: pw.BoxFit.contain)),
    ),
  );
  return document.save();
}

class _PosterArtwork extends StatelessWidget {
  const _PosterArtwork({required this.listing, required this.url});

  final ListingOutput listing;
  final Uri url;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final starts = listing.eventStartsAt;
    final place = listing.eventLocation;
    final ride = listing.kind == rideKind;
    return ColoredBox(
      color: Colors.white,
      child: DefaultTextStyle(
        style: const TextStyle(
          fontFamily: 'Manrope',
          fontSize: 14,
          color: Colors.black,
        ),
        textAlign: TextAlign.center,
        child: Padding(
          padding: const EdgeInsets.all(CampusSpace.md),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            spacing: CampusSpace.sm,
            children: [
              Text(
                listing.title,
                style: const TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w700,
                ),
              ),
              if (starts != null)
                Text(
                  formatCityTime(
                    starts,
                    timezone: listing.cityTimezone,
                    city: listing.cityTimezone,
                    l10n: l,
                    includeDate: true,
                    alwaysShowZone: true,
                  ),
                ),
              if (place != null && place.isNotEmpty)
                Text(
                  ride
                      ? l.rideDeparturePlaceValue(place)
                      : l.eventLocationValue(place),
                ),
              if (listing.rideDestination case final destination? when ride)
                Text(l.rideDestinationValue(destination)),
              SizedBox.square(
                dimension: 152,
                child: QrImageView(
                  data: url.toString(),
                  semanticsLabel: l.listingPoster,
                  backgroundColor: Colors.white,
                  padding: const EdgeInsets.all(CampusSpace.md),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
