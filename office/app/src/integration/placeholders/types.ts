export interface PlaceholderViewProps {
  template: string
  state: Record<string, unknown>
  readOnly?: boolean
  /** File name of an import the placeholder cannot show. */
  importInfo?: string
  /** Runs a command on the placeholder API (thumbnail clicks and so on). */
  run?: (command: string, args?: unknown) => void
  title?: string
}
