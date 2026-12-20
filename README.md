# Druid Form Bars

A WoW Forever addon for druids. Reshift out of a slow or root without your action bars falling back to your caster spells, and give Action Bars 2-8 a different set of abilities in each form.

## How it works

- **Reshift without losing your bars.** On Forever, reshifting in place (casting Cat Form while already in Cat Form, to break a slow or root) leaves the game reporting "no form" for about 1.5 seconds. During that time the main bar drops to your caster spells. With the addon's reshift macro your form's bars stay up the whole time. If you press it again during those 1.5 seconds, it still casts the form you were reshifting.
- **One reshift button for every form.** The addon makes an `AutoReshift` macro the first time you log in. You'll find it in `/macro` under your character's macros: drag it to your bar. It reshifts whatever form you're in (Cat, Bear, Moonkin, Travel or Aquatic), and from caster form it shifts you into Cat. The addon keeps the macro up to date when you learn new forms.
- **Bars that switch by form.** Action Bars 2-8 can each show different abilities in Cat, Bear and Moonkin Form. Each set of 12 comes from a hidden page that no bar shows (pages 11 and 8, or the main bar's page 2), or is borrowed from a bar you keep turned off. By default, Action Bar 2 (bottom left) uses hidden page 11 for Cat, hidden page 8 for Bear and Action Bar 8's slots for Moonkin, so keep Action Bar 8 turned off.
- **Settings.** Options > AddOns > Druid Form Bars, or type `/formbars`. Each bar has a dropdown for each form. **Preview** shows a form's bars while you stay in caster form, so you can drag abilities onto them. The panel warns you if two bars share the same slots, if a bar you're borrowing slots from is turned on, if you use the main bar's page 2, or if you use page 8 and know Tree of Life, whose bar is page 8.
- It works in combat. It does nothing on other classes.

## Install

Download the latest `DruidFormBars-<version>.zip` from the [Releases](https://github.com/Salahaja/DruidFormBars/releases) page and extract it into `World of Warcraft\_forever_\Interface\AddOns\`. You should end up with `Interface\AddOns\DruidFormBars\DruidFormBars.toc`. Do **not** use the "Source code" links. Then restart the game fully: a new addon isn't picked up by `/reload`.

## If the AutoReshift macro isn't there

Sometimes the addon can't make the macro. If so, make it yourself:

1. Type `/macro` and click **New**. Either tab works.
2. Give it any name and pick the red question mark icon, so the icon can follow your form.
3. Paste this as the macro text:

   ```
   #showtooltip
   #DruidFormBars
   /click DruidFormBarsReshift
   ```

4. Drag it to your bar.

Keep the `#DruidFormBars` line. After your next `/reload`, the addon fills in the first line for your forms, so the icon shows the form it will cast. `/formbars status` should then end with `reshift macro: <your macro's name> ... - ready`. The macro only works while the addon is installed.

## Commands

- `/formbars` opens the settings.
- `/formbars cat`, `/formbars bear` or `/formbars moonkin` previews that form's bars. `/formbars off` stops the preview, and so does entering combat.
- `/formbars status` shows what the game reports about your form and bars, and whether your reshift macro is working. Include it if you report a problem.

## Notes

- Any macro containing the line `#DruidFormBars` belongs to the addon, and it rewrites that macro's text to keep it current. The macro's name, icon and place on your bar stay the same. If you don't want the addon touching it, remove that line, or untick the AutoReshift option in the settings.
- If you already have a macro named `AutoReshift`, the addon leaves it alone and tells you in chat.
