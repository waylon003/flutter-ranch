import type { GlobalThemeOverrides } from 'naive-ui'
export const token = (name:string) => getComputedStyle(document.documentElement).getPropertyValue('--'+name).trim()
const accent=token('brand-accent'), action=token('action-primary')
export const theme:GlobalThemeOverrides={
 common:{primaryColor:action,primaryColorHover:token('action-hover'),primaryColorPressed:action,primaryColorSuppl:accent,
 placeholderColor:token('text-muted'),borderColor:token('border-strong'),textColor1:token('ink'),textColor2:token('text-secondary'),textColor3:token('text-muted'),
 borderRadius:'8px',fontFamily:'inherit',heightMedium:'39px',successColor:token('success'),errorColor:token('danger'),infoColor:token('info'),warningColor:token('warning')},
 Input:{borderFocus:'1px solid '+accent,borderHover:'1px solid '+accent,boxShadowFocus:token('focus'),caretColor:accent},
 Select:{peers:{InternalSelection:{borderFocus:'1px solid '+accent,borderActive:'1px solid '+accent,borderHover:'1px solid '+accent,boxShadowFocus:token('focus'),boxShadowActive:token('focus')},InternalSelectMenu:{optionColorActive:token('brand-accent-soft')}}},
}
