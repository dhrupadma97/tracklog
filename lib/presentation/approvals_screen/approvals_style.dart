import 'package:flutter/material.dart';

import '../../theme/app_theme.dart';

// The main app's dark look (as Reconcile and the Muster use it).
const kApBg = AppTheme.backgroundDark;
const kApSurface = Color(0xFF0D1520);
const kApLine = Color(0xFF1E293B);
const kApText = Color(0xFFDFE2F0);
const kApMuted = Color(0xFF94A0BC);
const kApTeal = AppTheme.primary;
const kApAmber = Color(0xFFFFB547);
const kApRed = Color(0xFFFF6B6B);
const kApGreen = Color(0xFF22C55E);

BoxDecoration apCard() => BoxDecoration(
      color: kApSurface,
      borderRadius: BorderRadius.circular(14),
      border: Border.all(color: kApLine),
    );

Widget apLabel(String text) => Text(text,
    style: const TextStyle(
        color: kApTeal, fontSize: 11, fontWeight: FontWeight.w800, letterSpacing: 1.4));

Widget apChip(String text, Color colour, {Key? key}) => Container(
      key: key,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: colour.withAlpha(30),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: colour.withAlpha(140)),
      ),
      child: Text(text, style: TextStyle(color: colour, fontSize: 12, fontWeight: FontWeight.w700)),
    );

Widget apNotice(String text, Color colour, IconData icon, {Key? key}) => Container(
      key: key,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: colour.withAlpha(24),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: colour.withAlpha(120)),
      ),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(icon, size: 18, color: colour),
        const SizedBox(width: 8),
        Expanded(child: Text(text, style: TextStyle(color: colour, fontSize: 13, height: 1.3))),
      ]),
    );

InputDecoration apInput(String label) => InputDecoration(
      labelText: label,
      labelStyle: const TextStyle(color: kApMuted),
      filled: true,
      fillColor: kApBg,
      enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: kApLine)),
      focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: kApTeal)),
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
    );
