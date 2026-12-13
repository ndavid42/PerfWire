# frozen_string_literal: true

require 'sketchup.rb'
require 'fileutils'
require_relative 'settings'
require_relative 'wire_builder'
require_relative 'crossing'
require_relative 'wire_tool'

module DaveTools
  module PerfWire
    # CSV flavour: ';' separator and ',' decimal mark suit Hungarian-locale Excel.
    # Change to ',' and '.' for an English-locale Excel.
    CSV_SEP = ';'
    CSV_DECIMAL = ','

    def self.model
      Sketchup.active_model
    end

    def self.start_tool
      model.select_tool(WireTool.new)
    end

    def self.selected_wires
      model.selection.select { |e| WireBuilder.wire?(e) }
    end

    def self.select_all_wires
      wires = model.active_entities.select { |e| WireBuilder.wire?(e) }
      model.selection.clear
      model.selection.add(wires)
      UI.messagebox('No wires found in the current context.') if wires.empty?
    end

    def self.edit_selected
      wires = selected_wires
      if wires.empty?
        UI.messagebox('Select one or more wires first.')
        return
      end
      res = UI.inputbox(['Net name', 'Colour'], [Settings.get('net').to_s, Settings.get('color')],
                        ['', Settings.color_names.join('|')], 'Edit selected wires')
      WireBuilder.restyle(model, wires, net: res[0], color: res[1]) if res
    end

    def self.toggle_visibility
      t = WireBuilder.tag(model)
      t.visible = !t.visible?
    end

    def self.delete_all
      wires = WireBuilder.all_wires(model)
      if wires.empty?
        UI.messagebox('No wires found.')
        return
      end
      return unless UI.messagebox("Delete all #{wires.size} wires?", MB_YESNO) == IDYES

      model.start_operation('Delete all wires', true)
      wires.each { |w| w.erase! if w.valid? }
      model.commit_operation
    end

    def self.num(v)
      format('%.2f', v).tr('.', CSV_DECIMAL)
    end

    def self.quote(s)
      "\"#{s.to_s.gsub('"', '""')}\""
    end

    # Real-world lengths: model length divided by the model scale, plus the
    # extra stripping allowance at both ends.
    def self.report
      wires = WireBuilder.all_wires(model)
      if wires.empty?
        UI.messagebox('No wires found.')
        return
      end
      a = WireBuilder::ATTR
      rows = wires.map do |g|
        scale = [g.get_attribute(a, 'model_scale').to_f, 0.01].max
        len = g.get_attribute(a, 'length_model_mm').to_f / scale
        cut = len + (2 * g.get_attribute(a, 'extra_mm').to_f)
        [g.name, g.get_attribute(a, 'net').to_s, g.get_attribute(a, 'color').to_s,
         g.get_attribute(a, 'segments').to_i, len, cut]
      end

      by_color = Hash.new { |h, k| h[k] = [0, 0.0] }
      rows.each do |r|
        by_color[r[2]][0] += 1
        by_color[r[2]][1] += r[5]
      end
      total_cut = rows.sum { |r| r[5] }
      text = "Wires: #{rows.size}\nTotal cut length (real size): #{format('%.1f', total_cut)} mm\n\n"
      by_color.each { |c, (n, len)| text += "#{c}: #{n} pcs, #{format('%.1f', len)} mm\n" }
      text += "\nExport the wire list as CSV?"
      return unless UI.messagebox(text, MB_YESNO) == IDYES

      dir = model.path.to_s.empty? ? '' : File.dirname(model.path)
      path = UI.savepanel('Export wire list', dir, 'wires.csv')
      return unless path

      lines = [%w[Name Net Colour Segments Length_mm Cut_length_mm].join(CSV_SEP)]
      rows.each do |r|
        lines << [quote(r[0]), quote(r[1]), quote(r[2]), r[3], num(r[4]), num(r[5])].join(CSV_SEP)
      end
      File.write(path, "﻿#{lines.join("\r\n")}\r\n", encoding: 'UTF-8')
    end

    # Removes the extension files from the Plugins folder (needed because an
    # unsigned extension cannot be removed from the Extension Manager).
    def self.uninstall
      dir = __dir__
      loader = File.join(File.dirname(dir), 'dave_perfwire.rb')
      unless File.basename(dir) == 'dave_perfwire' && File.exist?(loader)
        UI.messagebox("Can't find the installed PerfWire files, so nothing was removed.\n#{dir}")
        return
      end

      ask = "Uninstall PerfWire?\n\nThis deletes:\n#{loader}\n#{dir}\n\n" \
            'Wires already in your models stay as normal groups. SketchUp must be restarted afterwards.'
      return unless UI.messagebox(ask, MB_YESNO) == IDYES

      wires = WireBuilder.all_wires(model)
      if wires.any? &&
         UI.messagebox("Also delete the #{wires.size} wire(s) in the open model?", MB_YESNO) == IDYES
        model.start_operation('Delete all wires', true)
        wires.each { |w| w.erase! if w.valid? }
        model.commit_operation
      end

      begin
        Sketchup.extensions.find { |x| x.name == 'PerfWire' }&.uncheck
      rescue StandardError
        nil
      end
      begin
        FileUtils.rm_rf(dir)
        File.delete(loader)
      rescue StandardError => e
        UI.messagebox("Some files could not be deleted:\n#{e.message}\n\nClose SketchUp and delete them by hand.")
        return
      end
      UI.messagebox('PerfWire was removed. Restart SketchUp to finish (the menu disappears after the restart).')
    end

    def self.drive_help
      UI.messagebox(<<~TEXT)
        DRIVE MODE - click the start mark with the Wire tool, then use the keys:

        Up / W            forward one hole
        Down / S          back one hole
        Left / A          turn left 90 deg   (hold Shift, or press ,  for 45 deg)
        Right / D         turn right 90 deg  (hold Shift, or press .  for 45 deg)
        PageUp / E        go up one wire level (to pass over another wire)
        PageDown / Q      go down one level (back towards the board)
        V                 via: through the board, continue on the other side
        G                 snap the heading to the nearest board axis (X+, Y-, ...)
        number + Enter    forward that many holes: 3, 2.5, -1 (back);
                          or a real length such as 6mm
        Backspace         undo the last step
        Enter             finish the wire        Esc  cancel

        Home / End / C    change wire colour     H  auto-hop on/off
        (If a key does nothing, type  DaveTools::PerfWire.debug_keys = true  in the
         Ruby Console: the tool then prints every key code it receives.)
        Mouse clicks still work and can be mixed with the keys.
        The green arrow shows where the next step goes.
        Heading and level are shown in the status bar.
      TEXT
    end

    ICON_DIR = File.join(__dir__, 'icons')

    def self.toggle_auto_hop
      Settings.set('auto_hop', Settings.yes?('auto_hop') ? 'No' : 'Yes')
      WireTool.current&.reload_settings
    end

    def self.settings_dialog
      WireTool.current&.reload_settings if Settings.dialog
    end

    def self.wires_hidden?
      t = model.layers[WireBuilder::TAG_NAME]
      !t.nil? && !t.visible?
    end

    # One command object is shared by the menu and the toolbar.
    def self.command(title, tip, icon, &action)
      cmd = UI::Command.new(title, &action)
      cmd.tooltip = tip
      cmd.status_bar_text = tip
      cmd.small_icon = File.join(ICON_DIR, "#{icon}_16.png")
      cmd.large_icon = File.join(ICON_DIR, "#{icon}_24.png")
      cmd
    end

    unless file_loaded?(__FILE__)
      cmd_tool = command('Wire tool',
                         'PerfWire: route a wire between marks (click, or drive with the keys)',
                         'wire_tool') { start_tool }
      cmd_settings = command('Wire settings...',
                             'PerfWire settings: diameter, colour, net, hole pitch ...',
                             'settings') { settings_dialog }
      cmd_hop = command('Auto hop over crossing wires',
                        'Automatic hop over crossing wires on/off (applies from the next wire)',
                        'autohop') { toggle_auto_hop }
      cmd_hop.set_validation_proc { Settings.yes?('auto_hop') ? MF_CHECKED : MF_UNCHECKED }
      cmd_hide = command('Hide / show wires',
                         'Hide or show all PerfWire wires (pressed = hidden)',
                         'visibility') { toggle_visibility }
      cmd_hide.set_validation_proc { wires_hidden? ? MF_CHECKED : MF_UNCHECKED }
      cmd_list = command('Wire list / cut lengths (CSV)...',
                         'Wire list and cut lengths, export to CSV',
                         'wirelist') { report }
      cmd_help = command('Drive keys help...',
                         'Keyboard drive mode: list of keys',
                         'help') { drive_help }

      menu = UI.menu('Extensions').add_submenu('PerfWire')
      menu.add_item(cmd_tool)
      menu.add_item(cmd_settings)
      menu.add_item(cmd_hop)
      menu.add_item(cmd_help)
      menu.add_separator
      menu.add_item('Select all wires') { select_all_wires }
      menu.add_item('Edit selected wires (net / colour)...') { edit_selected }
      menu.add_item(cmd_hide)
      menu.add_separator
      menu.add_item(cmd_list)
      menu.add_item('Delete all wires') { delete_all }
      menu.add_separator
      menu.add_item('Uninstall PerfWire...') { uninstall }

      toolbar = UI::Toolbar.new('PerfWire')
      toolbar.add_item(cmd_tool)
      toolbar.add_item(cmd_settings)
      toolbar.add_separator
      toolbar.add_item(cmd_hop)
      toolbar.add_item(cmd_hide)
      toolbar.add_separator
      toolbar.add_item(cmd_list)
      toolbar.add_item(cmd_help)
      toolbar.get_last_state == TB_NEVER_SHOWN ? toolbar.show : toolbar.restore

      file_loaded(__FILE__)
    end
  end
end
