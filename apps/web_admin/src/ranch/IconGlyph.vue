<script setup lang="ts">
withDefaults(
  defineProps<{
    name: string
    size?: number | string
    strokeWidth?: number | string
  }>(),
  {
    size: 19,
    strokeWidth: 1.75,
  },
)
const strokes: Record<string, string> = {
  flocks:'M3 9l4-3 4 3-4 3z M13 9l4-3 4 3-4 3z M8 16l4-3 4 3-4 3z',
  sheep:'M6 10Q2 10 3 6Q5 4 7 6C8 1 16 1 17 6Q20 4 21 6Q22 10 18 10L16 18Q12 23 8 18Z M9 11v1 M15 11v1 M11 16h2',
  ranches:'M3 21V5h10v16 M13 10h8v11H2 M6 9h4 M6 13h4 M16 14h2 M7 21v-4h2v4',
  overview: 'M3 3h7v10H3z M14 3h7v6h-7z M3 17h7v4H3z M14 13h7v8h-7z',
  zones: 'M3 5l6-2 6 2 6-2v16l-6 2-6-2-6 2z M9 3v16 M15 5v16',
  BUILDING: 'M4 20V9l8-5 8 5v11H4Z M9 20v-6h6v6 M9 11h2 M13 11h2',
  VEHICLE: 'M3 14l2-5h10l3 5v4h-2 M3 14v4h2 M5 18a2 2 0 1 0 4 0a2 2 0 1 0-4 0 M15 18a2 2 0 1 0 4 0a2 2 0 1 0-4 0 M9 18h6',
  STRUCTURE: 'M3 20h18 M5 20V7 M12 20V7 M19 20V7 M3 10h18 M3 15h18',
  PLANT: 'M4 15h9l2-5h4v5 M7 17a3 3 0 1 0 0 .01 M17 18a2 2 0 1 0 0 .01 M10 10V6h4',
  EQUIPMENT: 'M14.7 6.3a3.5 3.5 0 0 0-4.9 4.9L5 16a1.4 1.4 0 1 0 2 2l4.8-4.8a3.5 3.5 0 0 0 4.9-4.9l-2 2-2-2 2-2Z',
  fence: 'M4 21V5h4v16 M16 21V5h4v16 M2 9h20 M2 16h20 M4 5l2-3 2 3 M16 5l2-3 2 3',
  cattle: 'M5 9Q2 8 3 5l4 2 M19 9q3-1 2-4l-4 2 M6 9q0-3 6-3t6 3v7q0 4-6 5-6-1-6-5z M9 11v1 M15 11v1 M10 15q2 2 4 0',
  devices: 'M6 4h12v16H6z M9 8h6 M11 16h2 M3 8v8 M21 8v8',
  wool: 'M3 20h18 M5 16v-5 M10 16V4 M15 16V7 M20 16v-3',
  camera: 'M3 5h12v14H3z M15 10l6-4v12l-6-4',
  livestock: 'M2 12l10-9 10 9 M4 10v11h16V10 M8 21v-8h8v8 M8 13l8 8 M16 13l-8 8',
  members: 'M15 8a4 4 0 1 1-8 0 4 4 0 1 1 8 0 M3 21v-1a7 5 0 0 1 14 0v1 M18 5a4 4 0 0 1 0 7 M20 16q2 1 2 5',
  refresh: 'M20 10a8 8 0 1 0-1 6 M20 4v6h-6',
  mail: 'M3 5h18v14H3z M3 6l9 7 9-7',
  publish: 'M12 16V3 M7 8l5-5 5 5 M4 14v6h16v-6',
  document: 'M5 3h9l5 5v13H5z M14 3v6h5 M9 13h6 M9 17h6',
  settings: 'M4 6h6 M14 6h6 M4 12h10 M18 12h2 M4 18h2 M10 18h10 M10 4h4v4h-4z M14 10h4v4h-4z M6 16h4v4H6z',
  search: 'M17 17l5 5 M18 10a8 8 0 1 1-16 0 8 8 0 1 1 16 0',
  home: 'M3 12l9-9 9 9 M5 10v11h5v-7h4v7h5V10',
  fit: 'M3 9V3h6 M15 3h6v6 M21 15v6h-6 M9 21H3v-6 M15 12a3 3 0 1 1-6 0 3 3 0 1 1 6 0',
  fullscreen: 'M3 9V3h6 M15 3h6v6 M21 15v6h-6 M9 21H3v-6',
  exitFullscreen: 'M9 3v6H3 M15 3v6h6 M15 21v-6h6 M9 21v-6H3',
  layers: 'M2 7l10-5 10 5-10 5z M2 12l10 5 10-5 M2 17l10 5 10-5',
  undo: 'M9 4L3 10l6 6 M3 10h11q7 0 7 9',
  redo: 'M15 4l6 6-6 6 M21 10H10q-7 0-7 9',
  clearBoundary: 'M3 6h18 M6 6l1 15h10l1-15 M9 6V3h6v3 M10 10v7 M14 10v7',
  collapse: 'M14 6l-6 6 6 6',
  expand: 'M10 6l6 6-6 6',
  plus: 'M12 4v16 M4 12h16',
  minus: 'M5 12h14',
  close: 'M6 6l12 12 M18 6L6 18',
  check: 'M5 13l4 4L19 7',
  chevronDown: 'M6 9l6 6 6-6',
  chevronUp: 'M18 15l-6-6-6 6',
  chevronLeft: 'M15 6l-6 6 6 6',
  chevronRight: 'M9 6l6 6-6 6',
  arrowUpRight: 'M7 17L17 7 M8 7h9v9',
  menu: 'M4 6h16 M4 12h16 M4 18h16',
  lock: 'M7 11V8a5 5 0 0 1 10 0v3 M5 11h14v9H5z',
  moreHorizontal: 'M5 12h.01 M12 12h.01 M19 12h.01',
  upload: 'M12 16V4 M7 9l5-5 5 5 M4 20h16',
  tasks: 'M9 6h11 M9 12h11 M9 18h11 M4 6l1 1 2-2 M4 12l1 1 2-2 M4 18h2',
  assets: 'M3 10l9-6 9 6v10H3V10z M9 20v-6h6v6',
  enterprises: 'M4 19h16 M6 19V9h4v10 M14 19V5h4v14',
  finance: 'M4 5h16v14H4z M4 10h16 M9 15h2 M13 15h3',
  filter: 'M3 5h18l-7 8v5l-4 2v-7L3 5z',
  palette: 'M12 3a9 9 0 1 0 0 18h1.5a2.5 2.5 0 0 0 0-5H12a2 2 0 0 1 0-4h6a3 3 0 0 0 3-3 6 6 0 0 0-9-6z',
  edit: 'M4 20h4l10.5-10.5a2.1 2.1 0 0 0-3-3L5 17v3z M13.5 6.5l4 4',
  list: 'M8 6h13 M8 12h13 M8 18h13 M3 6h.01 M3 12h.01 M3 18h.01',
  transfer: 'M7 7h11l-3-3 M17 17H6l3 3',
  arrowRight: 'M5 12h14 M13 6l6 6-6 6',
  calendar: 'M4 6h16v14H4z M8 3v4 M16 3v4 M4 10h16 M8 14h2 M12 14h2 M16 14h2',
  inventory: 'M3 7l9-4 9 4-9 4-9-4z M3 7v10l9 4 9-4V7 M12 11v10',
  download: 'M12 4v11 M7 11l5 5 5-5 M4 19h16',
  history: 'M3 12a9 9 0 1 0 3-6.7L3 8 M3 3v5h5 M12 7v5l3 2',
  sun: 'M12 8a4 4 0 1 0 0 8 4 4 0 1 0 0-8z M12 2v2 M12 20v2 M4.9 4.9l1.4 1.4 M17.7 17.7l1.4 1.4 M2 12h2 M20 12h2 M4.9 19.1l1.4-1.4 M17.7 6.3l1.4-1.4',
  moon: 'M21 12.8A9 9 0 1 1 11.2 3a7 7 0 0 0 9.8 9.8z',
  monitor: 'M3 5h18v12H3z M8 21h8 M12 17v4',
  rotateCcw: 'M3 12a9 9 0 1 0 3-6.7L3 8 M3 3v5h5',
  cloud: 'M6.5 19h11a4.5 4.5 0 0 0 .9-8.9A6 6 0 0 0 6.8 8.3 4 4 0 0 0 6.5 19z',
  rain: 'M6.5 15h11a4.5 4.5 0 0 0 .9-8.9A6 6 0 0 0 6.8 4.3 4 4 0 0 0 6.5 15z M8 19l-1 2 M12 19l-1 2 M16 19l-1 2',
  wind: 'M3 8h11a2 2 0 1 0-2-2 M3 12h15a2 2 0 1 1-2 2 M3 16h8a2 2 0 1 1-2 2',
  market: 'M3 17l6-6 4 4 8-8 M15 7h6v6',
  table: 'M3 5h18v14H3z M3 10h18 M3 15h18 M9 10v9 M15 10v9',
  treatment: 'M18 2l4 4 M17 7l3-3 M19 9L8.7 19.3a1 1 0 0 1-1.4 0l-2.6-2.6a1 1 0 0 1 0-1.4L15 5 M9 11l4 4 M5 19l-3 3 M14 4l6 6',
  sliders: 'M4 21v-7 M4 10V3 M12 21v-9 M12 8V3 M20 21v-5 M20 12V3 M1 14h6 M9 8h6 M17 16h6',
}
strokes.SHEEP = strokes.sheep
strokes.CATTLE = strokes.cattle
strokes.OTHER = strokes.flocks
strokes.wool_analyzer = strokes.wool
strokes.ai_camera = strokes.camera
strokes.rfid_printer = 'M6 8V3h12v5 M6 17H3V8h18v9h-3 M6 14h12v7H6z M17 11h1'
</script>

<template>
  <svg
    class="icon-glyph"
    viewBox="0 0 24 24"
    :width="size"
    :height="size"
    fill="none"
    stroke="currentColor"
    :stroke-width="strokeWidth"
    stroke-linejoin="round"
    stroke-linecap="round"
    aria-hidden="true"
  >
    <path :d="strokes[name]" />
  </svg>
</template>

<style scoped>
.icon-glyph {
  display: inline-block;
  vertical-align: middle;
  flex-shrink: 0;
}
</style>
