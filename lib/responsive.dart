import 'package:flutter/widgets.dart';

/// Layout breakpoint: at/above this width we use the desktop layout (sidebar,
/// multi-column grids, centered content); below it the mobile layout.
const double kWideBreakpoint = 900;

/// Centering cap so content doesn't stretch edge-to-edge on huge monitors.
const double kMaxContent = 1500;

/// Devuelve true si estamos en landscape O si el ancho supera el breakpoint.
/// Así en móvil horizontal se ve igual que en Windows (con sidebar completo).
bool isWide(BuildContext context) {
  final size = MediaQuery.sizeOf(context);
  final orientation = MediaQuery.orientationOf(context);
  // Landscape → siempre layout desktop (móvil en horizontal = tablet/TV)
  if (orientation == Orientation.landscape) return true;
  return size.width >= kWideBreakpoint;
}

/// Column count for a grid given the available [width] and a target [tile] size.
int gridColumns(double width, {double tile = 170, int min = 3, int max = 8}) {
  final n = (width / tile).floor();
  return n.clamp(min, max);
}
