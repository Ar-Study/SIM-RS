# MediCare+ Design System — SIM-RS

Trustworthy, sterile-clean, calming blue clinical design system for hospital portals and patient management systems. Prioritizes clarity, trust, WCAG AA+ accessibility, 44px touch targets, and error prevention.

## Colors (60-30-10)
- **Background (60%)**: `#FAFCFF` (Very pale blue-white page background)
- **Surface (30%)**: `#FFFFFF` (Cards, panels, form containers), Border `#E2E8F0` / Input Border `#CBD5E1`
- **Text**: Primary `#0F172A`, Secondary `#475569`, Muted/Placeholder `#94A3B8`
- **Primary / CTA (10%)**: `#0077B6` (Med Blue — hover `#006399`, active `#005280`, tint `#F0F7FF` / `#E0EFFF`)
- **Secondary**: `#48CAE4` (Light Blue — supporting accents, charts, badges)
- **Tertiary**: `#90E0EF` (Pale Cyan — highlights, progress bars, tags)
- **Status**:
  - Success: `#059669` (bg `#ECFDF5`, border `#A7F3D0`)
  - Warning: `#D97706` (bg `#FFFBEB`, border `#FDE68A`)
  - Error / Destructive: `#DC2626` (bg `#FEF2F2`, border `#FECACA`, hover `#B91C1C`)
  - Info: `#0077B6` (bg `#F0F7FF`, border `#90E0EF`)

## Typography
- **Headline**: `Figtree` — Display `34px/1.2` bold, Headline `26px/1.3` bold, Subhead `20px/1.4` semibold
- **Body**: `Open Sans` — Body Large `18px/1.6`, Body `16px/1.6`, Body Small `14px/1.55`, Caption `12px/1.5` medium, Overline `11px/1.4` bold uppercase (`0.08em`)
- **Mono**: `IBM Plex Mono` `14px/1.6` — Medical record numbers (No. RM), ICD codes, queue tickets, dosages, timestamps

## Spacing, Radius & Elevation
- **Base unit**: `8px` (`4, 8, 16, 24, 32, 40, 48, 64, 80`), card padding `p-4 md:p-6`
- **Radius**: `4px` (chips/status), `8px` (default: buttons, inputs, cards), `12px` (modals), `9999px` (avatars/pills)
- **Elevation**: Subtle `0 1px 3px rgba(0,0,0,0.06), 0 1px 2px rgba(0,0,0,0.04)`, Medium `0 4px 12px rgba(0,0,0,0.07), 0 1px 3px rgba(0,0,0,0.04)`
- **Focus Ring**: `2px` `#FAFCFF` + `4px` `#0077B6` (Error Halo: `#DC2626`)
- **Touch Target**: Minimum `44px` height on all buttons, inputs, and interactive controls

## Do's & Don'ts
- **Do** pair color-coded status chips with text labels and icons (never color alone).
- **Do** use `IBM Plex Mono` for No. RM, medical codes, queue numbers, and numeric KPIs.
- **Do** wrap all data tables in `overflow-x-auto` and prevent horizontal scroll (`overflow-x-hidden`).
- **Don't** use red (`#DC2626`) for anything other than errors, critical alerts, or destructive actions.
- **Don't** use flashy AI gradients, neon accents, or low-contrast gray text on clinical data.
