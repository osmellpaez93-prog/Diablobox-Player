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
  if (orientation == Orientation.landscape) return true;
  return size.width >= kWideBreakpoint;
}

/// Column count for a grid given the available [width] and a target [tile] size.
int gridColumns(double width, {double tile = 170, int min = 3, int max = 8}) {
  final n = (width / tile).floor();
  return n.clamp(min, max);
}

/// Escala proporcional al ALTO de pantalla. En landscape el alto es el cuello
/// de botella. 1.0 en 1080px (PC), ~0.5 en móvil landscape (~400-540px).
/// Nunca baja de 0.5 para mantener legibilidad.
double uiScale(BuildContext context) {
  final h = MediaQuery.sizeOf(context).height;
  return (h / 1080).clamp(0.5, 1.0);
}