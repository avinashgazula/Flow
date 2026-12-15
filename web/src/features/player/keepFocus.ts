/** Keeps focus where it was when a control is clicked with a mouse, so Space still plays and
 *  pauses instead of pressing the last button again. Keyboard focus is untouched. */
export const keepFocus = (e: React.MouseEvent) => e.preventDefault()
