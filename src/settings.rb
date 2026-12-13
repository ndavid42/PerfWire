# frozen_string_literal: true

module DaveTools
  module PerfWire
    module Settings
      SECTION = 'DaveTools_PerfWire'
      MAX_DIAMETER_MM = 14.0 # model millimetres (= radius 7)
      MIN_DIAMETER_MM = 0.2

      COLORS = {
        'Red' => [200, 30, 30],
        'Black' => [35, 35, 35],
        'Blue' => [30, 80, 200],
        'Green' => [30, 150, 60],
        'Yellow' => [230, 200, 30],
        'White' => [240, 240, 240],
        'Orange' => [240, 130, 20],
        'Brown' => [110, 60, 30],
        'Grey' => [140, 140, 140],
        'Tinned (silver)' => [190, 190, 200]
      }.freeze

      # Lengths marked "model" are in millimetres of the SketchUp model
      # (which is drawn 10x bigger than the real board).
      DEFAULTS = {
        'wire_dia_mm' => 8.0,
        'lift_mm' => 0.0,
        'sides' => 12,
        'color' => 'Red',
        'net' => '',
        'model_scale' => 10.0,
        'board_mm' => 16.0,
        'auto_hop' => 'Yes',
        'hop_gap_mm' => 0.5,
        'snap_only' => 'No',
        'extra_mm' => 5.0,
        'pitch_mm' => 2.54
      }.freeze

      def self.get(key)
        Sketchup.read_default(SECTION, key, DEFAULTS[key])
      end

      def self.set(key, value)
        Sketchup.write_default(SECTION, key, value)
      end

      def self.yes?(key)
        get(key).to_s == 'Yes'
      end

      def self.diameter_mm
        get('wire_dia_mm').to_f.clamp(MIN_DIAMETER_MM, MAX_DIAMETER_MM)
      end

      def self.color_names
        COLORS.keys
      end

      def self.rgb(name = get('color'))
        COLORS[name] || COLORS.values.first
      end

      def self.next_color(step)
        names = color_names
        i = names.index(get('color')) || 0
        set('color', names[(i + step) % names.size])
        get('color')
      end

      # Returns true if the user pressed OK.
      def self.dialog
        prompts = [
          "Wire diameter (model mm, max #{MAX_DIAMETER_MM.to_i})",
          'Lift above surface (model mm)',
          'Colour',
          'Net name (optional)',
          'Model scale (10 = model is 10x real size)',
          'Board thickness for vias (model mm)',
          'Auto hop over crossing wires',
          'Hop clearance (model mm)',
          'Only snap to marks (inference points)',
          'Extra length per end (real mm, for cut list)',
          'Round sides (6-24)',
          'Hole pitch (real mm, for the drive keys)'
        ]
        defaults = [
          diameter_mm,
          get('lift_mm').to_f,
          get('color'),
          get('net').to_s,
          get('model_scale').to_f,
          get('board_mm').to_f,
          get('auto_hop').to_s,
          get('hop_gap_mm').to_f,
          get('snap_only').to_s,
          get('extra_mm').to_f,
          get('sides').to_i,
          get('pitch_mm').to_f
        ]
        lists = ['', '', color_names.join('|'), '', '', '', 'Yes|No', '', 'Yes|No', '', '', '']
        res = UI.inputbox(prompts, defaults, lists, 'PerfWire settings')
        return false unless res

        set('wire_dia_mm', res[0].to_f.clamp(MIN_DIAMETER_MM, MAX_DIAMETER_MM))
        set('lift_mm', [res[1].to_f, 0.0].max)
        set('color', res[2])
        set('net', res[3].to_s)
        set('model_scale', [res[4].to_f, 0.01].max)
        set('board_mm', [res[5].to_f, 0.1].max)
        set('auto_hop', res[6])
        set('hop_gap_mm', [res[7].to_f, 0.0].max)
        set('snap_only', res[8])
        set('extra_mm', [res[9].to_f, 0.0].max)
        set('sides', res[10].to_i.clamp(6, 24))
        set('pitch_mm', [res[11].to_f, 0.1].max)
        true
      end
    end
  end
end
