import type { GlobalThemeOverrides } from 'naive-ui'
import type { ThemeSettings } from './themeMode'

export const token = (name: string, fallback = '') => {
  if (typeof document === 'undefined') return fallback
  const value = getComputedStyle(document.documentElement).getPropertyValue('--' + name).trim()
  return value || fallback
}

export function createThemeOverrides(theme: ThemeSettings): GlobalThemeOverrides {
  const { dark: isDark, primary, hover: primaryHover, pressed: primaryPressed, swatch: primarySuppl, focus: focusRing } = theme
  const {
    canvas, surface, elevated, subtle, sidebar,
    hairline: borderHairline, border: borderDefault, strong: borderHover,
    text: textPrimary, secondary: textSecondary, muted: textMuted,
  } = theme.tones
  const inputBg = isDark ? sidebar : surface
  const hoverBg = isDark ? 'rgba(255, 255, 255, 0.06)' : 'rgba(24, 24, 27, 0.05)'
  const pressedBg = isDark ? 'rgba(255, 255, 255, 0.09)' : 'rgba(24, 24, 27, 0.08)'
  const inputControl = {
    color: inputBg,
    colorFocus: inputBg,
    colorDisabled: subtle,
    border: `1px solid ${borderDefault}`,
    borderHover: `1px solid ${borderHover}`,
    borderFocus: `1px solid ${primarySuppl}`,
    boxShadowFocus: focusRing,
    caretColor: primarySuppl,
  }

  return {
    common: {
      primaryColor: primary,
      primaryColorHover: primaryHover,
      primaryColorPressed: primaryPressed,
      primaryColorSuppl: primarySuppl,
      infoColor: isDark ? '#38BDF8' : '#0284C7',
      infoColorHover: isDark ? '#7DD3FC' : '#0369A1',
      infoColorPressed: isDark ? '#0EA5E9' : '#075985',
      infoColorSuppl: isDark ? '#38BDF8' : '#0284C7',
      successColor: isDark ? '#34D399' : '#059669',
      successColorHover: isDark ? '#6EE7B7' : '#047857',
      successColorPressed: isDark ? '#10B981' : '#065F46',
      successColorSuppl: isDark ? '#34D399' : '#059669',
      warningColor: isDark ? '#FBBF24' : '#B45309',
      warningColorHover: isDark ? '#FCD34D' : '#92400E',
      warningColorPressed: isDark ? '#F59E0B' : '#78350F',
      warningColorSuppl: isDark ? '#FBBF24' : '#B45309',
      errorColor: isDark ? '#F87171' : '#DC2626',
      errorColorHover: isDark ? '#FCA5A5' : '#B91C1C',
      errorColorPressed: isDark ? '#EF4444' : '#991B1B',
      errorColorSuppl: isDark ? '#F87171' : '#DC2626',
      bodyColor: canvas,
      cardColor: surface,
      modalColor: elevated,
      popoverColor: elevated,
      tableColor: surface,
      tableColorHover: isDark ? 'rgba(255, 255, 255, 0.04)' : canvas,
      tableColorStriped: isDark ? 'rgba(255, 255, 255, 0.02)' : canvas,
      tableHeaderColor: isDark ? sidebar : subtle,
      inputColor: inputBg,
      inputColorDisabled: subtle,
      hoverColor: hoverBg,
      pressedColor: pressedBg,
      dividerColor: borderHairline,
      borderColor: borderDefault,
      textColorBase: textPrimary,
      textColor1: textPrimary,
      textColor2: textSecondary,
      textColor3: textMuted,
      placeholderColor: textMuted,
      borderRadius: theme.radius,
      borderRadiusSmall: theme.small,
      fontFamily: 'inherit',
      fontSize: '14px',
      fontSizeMedium: '14px',
      heightMedium: '38px',
      cubicBezierEaseInOut: 'cubic-bezier(0.2, 0, 0, 1)',
      boxShadow1: isDark ? '0 1px 2px rgba(0, 0, 0, 0.35)' : '0 1px 2px rgba(9, 9, 11, 0.05)',
      boxShadow2: isDark
        ? '0 0 0 1px rgba(255, 255, 255, 0.08), 0 12px 32px rgba(0, 0, 0, 0.48)'
        : '0 8px 24px rgba(9, 9, 11, 0.08)',
      boxShadow3: isDark
        ? '0 0 0 1px rgba(255, 255, 255, 0.10), 0 24px 64px rgba(0, 0, 0, 0.62)'
        : '0 18px 48px rgba(9, 9, 11, 0.12)',
    },
    Button: {
      fontWeight: '550',
      fontWeightStrong: '600',
      color: isDark ? 'rgba(255, 255, 255, 0.03)' : surface,
      colorHover: hoverBg,
      colorPressed: pressedBg,
      colorFocus: hoverBg,
      textColor: textPrimary,
      textColorHover: textPrimary,
      textColorPressed: textPrimary,
      textColorFocus: textPrimary,
      border: `1px solid ${borderDefault}`,
      borderHover: `1px solid ${borderHover}`,
      borderPressed: `1px solid ${borderHover}`,
      borderFocus: `1px solid ${primarySuppl}`,
      textColorPrimary: theme.onPrimary,
      textColorHoverPrimary: theme.onHover,
      textColorPressedPrimary: theme.onPressed,
      textColorFocusPrimary: theme.onHover,
      textColorDisabledPrimary: theme.onPrimary,
      textColorError: '#FFFFFF',
      textColorHoverError: '#FFFFFF',
      textColorPressedError: '#FFFFFF',
      textColorFocusError: '#FFFFFF',
      textColorDisabledError: '#FFFFFF',
    },
    Checkbox: {
      checkMarkColor: theme.onPrimary,
      borderRadius: theme.small,
    },
    Input: inputControl,
    InputNumber: {
      peers: { Input: inputControl },
    },
    Select: {
      peers: {
        InternalSelection: {
          ...inputControl,
          borderActive: `1px solid ${primarySuppl}`,
          boxShadowActive: focusRing,
        },
      },
    },
    DatePicker: {
      itemTextColorActive: theme.onPrimary,
      peers: { Input: inputControl },
    },
    Drawer: {
      color: surface,
    },
    Popover: {
      borderRadius: theme.popover,
    },
    Dropdown: {
      borderRadius: theme.popover,
    },
    Tooltip: {
      color: isDark ? '#27272A' : '#18181B',
      textColor: '#FAFAFA',
      borderRadius: theme.small,
    },
  }
}
