@Builder
export function SonicoreListSpinner() {
  LoadingProgress()
    .color('#16845F')
    .width(28).height(28)
    .accessibilityText($r('app.string.loading'))
}
