# Compact popover acceptance

- Default panel width **372 pt**, with **360–384 pt** as the target range if labels fit more cleanly at another width. Overview and details stay exactly the same width. Clamp on narrower displays. Do not use the old 456 pt width as the default.
- Keep primary text/metrics approximately **13–14 pt**. Reduce redundant cards, panel chrome and empty space rather than shrinking the type.
- Use one glass surface. Replace the three tall summary cards with a compact, readable single-line summary, optionally with subtle separators. Put instance actions and freshness where they do not push the content wider.
- Present GPUs as low-height rows with subtle dividers: left is GPU identity, right is aligned utilization and VRAM with tabular digits. Keep a quick visual meter and status; put the second full progress bar, exact long figures and process list in detail. Preserve actual monitoring, exact values in details, click targets, notifications, and keyboard/accessibility labels. Test long GPU names, readings, translations and four/eight visible GPUs; scroll inside the panel as needed.
- Verify the real window top aligns at the **menu-bar bottom (0 pt gap)**, opens down and right with edge clamps, and keeps its upper edge and x coordinate on switching view, refreshing, or changing between native Liquid Glass and frosted material. Test synthetic data only.
