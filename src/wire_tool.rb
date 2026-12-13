# frozen_string_literal: true

module DaveTools
  module PerfWire
    # Set to true in the Ruby Console (DaveTools::PerfWire.debug_keys = true)
    # to print every key press the tool receives.
    class << self
      attr_accessor :debug_keys
    end

    class WireTool
      # The tool that is active right now (so settings can be applied live).
      class << self
        attr_accessor :current
      end

      # One continuous stretch of wire on one side of the board.
      # pts are points on the board plane, lifts the extra manual height of
      # every point in inches (0 = lying on the board).
      Run = Struct.new(:n, :pts, :lifts)

      PLANE_TOL_MM = 5.0
      HISTORY_LIMIT = 300

      K_UP = defined?(VK_UP) ? VK_UP : 38
      K_DOWN = defined?(VK_DOWN) ? VK_DOWN : 40
      K_LEFT = defined?(VK_LEFT) ? VK_LEFT : 37
      K_RIGHT = defined?(VK_RIGHT) ? VK_RIGHT : 39
      K_PGUP = 33
      K_PGDN = 34
      K_END = 35
      K_HOME = 36
      K_SHIFT = defined?(CONSTRAIN_MODIFIER_KEY) ? CONSTRAIN_MODIFIER_KEY : 16
      K_COMMA = 188
      K_PERIOD = 190

      def initialize
        @ip = Sketchup::InputPoint.new
        @last_n = nil
        @last_plane = nil
        @obstacles = []
        @planes = []
        @message = ''
        @last_error = nil
        @mx = 0
        @my = 0
        @shift = false
        refresh_settings
        reset
      end

      def reset
        @runs = []
        @cursor = nil
        @snapped = false
        @tent_n = nil
        @heading = nil
        @level = 0
        @driving = false
        @history = []
      end

      # --- tool lifecycle -------------------------------------------------

      def activate
        WireTool.current = self
        @shift = false
        refresh_settings
        refresh_obstacles
        update_status
        Sketchup.active_model.active_view.invalidate
      end

      def deactivate(view)
        WireTool.current = nil if WireTool.current.equal?(self)
        view.invalidate
      end

      # Called after the settings dialog or a toolbar toggle, so the running
      # tool uses the new values at once (scale, pitch, diameter, hop ...).
      def reload_settings
        refresh_settings
        refresh_obstacles
        @message = format('Settings applied: scale %g, one hole = %.1f model mm.', @scale, step_len.to_mm)
        update_status
        Sketchup.active_model.active_view.invalidate
      end

      def resume(view)
        refresh_settings
        refresh_obstacles
        update_status
        view.invalidate
      end

      def onCancel(_reason, view)
        reset
        update_status
        view.invalidate
      end

      # --- input ----------------------------------------------------------

      def onMouseMove(flags, x, y, view)
        @shift = (flags & shift_mask) != 0
        @mx = x
        @my = y
        @ip.pick(view, x, y)
        update_cursor(view, x, y)
        view.tooltip = @snapped ? 'Mark' : ''
        view.invalidate
      end

      def onLButtonDown(_flags, x, y, view)
        @ip.pick(view, x, y)
        refresh_settings if @runs.empty?
        update_cursor(view, x, y)
        return unless @cursor

        if @runs.empty?
          start_run
        elsif @cursor.distance(@runs.last.pts.last) < 0.05.mm
          finish
          return
        else
          push_history
          run = @runs.last
          run.pts << @cursor
          run.lifts << lift_now
          sync_heading(run)
        end
        @driving = false
        @message = ''
        update_status
        view.invalidate
      end

      def onReturn(view)
        finish
        view.invalidate
      end

      def onKeyDown(key, _repeat, flags, view)
        puts "[PerfWire] key #{key} flags #{flags}" if PerfWire.debug_keys
        if key == K_SHIFT
          @shift = true
          return false # SketchUp keeps using Shift itself
        end

        # SketchUp does not reliably report Shift in the key flags, so the
        # Shift key press itself is tracked as well.
        turn = (@shift || (flags & shift_mask) != 0) ? 45 : 90
        case key
        when 87, K_UP then drive_forward(1)            # W / Up
        when 83, K_DOWN then drive_forward(-1)         # S / Down
        when 65, K_LEFT then drive_turn(turn)          # A / Left  (Shift = 45)
        when 68, K_RIGHT then drive_turn(-turn)        # D / Right (Shift = 45)
        when 69, K_PGUP then drive_level(1)            # E / PageUp
        when 81, K_PGDN then drive_level(-1)           # Q / PageDown
        when 71 then align_heading                     # G
        when 86 then add_via(view)                     # V
        when 67, K_HOME then Settings.next_color(1)    # C / Home
        when K_END then Settings.next_color(-1)        # End
        when 72 then toggle_hop                        # H
        when 8 then undo                               # Backspace
        when K_COMMA then drive_turn(45)               # , = turn left 45
        when K_PERIOD then drive_turn(-45)             # . = turn right 45
        else return false
        end
        update_status
        view.invalidate
        true
      end

      def onKeyUp(key, _repeat, _flags, _view)
        @shift = false if key == K_SHIFT
        false
      end

      def onUserText(text, view)
        if @runs.empty?
          set_diameter(text)
        else
          k = parse_forward(text)
          if k && !k.zero?
            drive_forward(k)
          else
            UI.beep
            @message = 'Type a number of holes (e.g. 3, 2.5, -1) or a length like 6mm.'
          end
        end
        update_status
        view.invalidate
      end

      # --- drawing --------------------------------------------------------

      def draw(view)
        col = Sketchup::Color.new(*Settings.rgb)
        path, stats = safe_path(@driving ? nil : @cursor)
        if path.size >= 2
          view.line_width = 4
          view.drawing_color = col
          view.draw_polyline(path)
        end
        # Orange X = where the tool thinks this wire crosses another one.
        view.draw_points(stats[:cross], 12, 4, 'orange') unless stats[:cross].empty?
        view.draw_points(path[0..-2], 8, 2, col) if path.size > 1
        draw_turtle(view) unless @runs.empty? || @heading.nil?
        return unless @cursor

        n = @runs.empty? ? @tent_n : @runs.last.n
        return unless n

        marker = @cursor + scaled(n, @radius.mm + @lift.mm)
        view.draw_points([marker], 10, 2, @snapped ? 'lime' : 'gray')
      end

      def getExtents
        bb = Geom::BoundingBox.new
        safe_path(@driving ? nil : @cursor).first.each { |p| bb.add(p) }
        bb.add(@cursor) if @cursor
        bb.add(turtle_tip) if !@runs.empty? && @heading
        bb
      end

      private

      def shift_mask
        defined?(CONSTRAIN_MODIFIER_MASK) ? CONSTRAIN_MODIFIER_MASK : 1
      end

      def refresh_settings
        @dia = Settings.diameter_mm
        @radius = @dia / 2.0
        @lift = Settings.get('lift_mm').to_f
        @sides = Settings.get('sides').to_i
        @extra = Settings.get('extra_mm').to_f
        @scale = Settings.get('model_scale').to_f
        @board = Settings.get('board_mm').to_f
        @hop = Settings.yes?('auto_hop')
        @gap = Settings.get('hop_gap_mm').to_f
        @snap_only = Settings.yes?('snap_only')
        @pitch = Settings.get('pitch_mm').to_f
      end

      def refresh_obstacles
        @obstacles, @planes = Hop.existing(Sketchup.active_model)
        puts "[PerfWire] hop-over: #{@obstacles.size} segment(s) from #{Hop.wire_count} wire(s), " \
             "#{@planes.size} wire plane(s) found"
      end

      def toggle_hop
        Settings.set('auto_hop', @hop ? 'No' : 'Yes')
        refresh_settings
        refresh_obstacles
        @message = "Auto-hop #{@hop ? 'ON' : 'OFF'}."
      end

      def set_diameter(text)
        v = begin
          Float(text.to_s.strip.tr(',', '.').sub(/mm\z/i, ''))
        rescue ArgumentError
          nil
        end
        if v && v.between?(Settings::MIN_DIAMETER_MM, Settings::MAX_DIAMETER_MM)
          Settings.set('wire_dia_mm', v)
          refresh_settings
        else
          UI.beep
          @message = "Diameter must be #{Settings::MIN_DIAMETER_MM} - #{Settings::MAX_DIAMETER_MM.to_i} mm."
        end
      end

      def update_status
        hop = @hop ? "ON, #{Hop.wire_count} wires known" : 'OFF'
        if @runs.empty?
          Sketchup.status_text =
            "PerfWire: click the START mark, then click more marks or drive with the keys " \
            "(Extensions > PerfWire > Drive keys help). H = auto-hop (#{hop}), " \
            "C/Home/End = colour (#{Settings.get('color')}), type diameter in mm + Enter. #{@message}"
          Sketchup.vcb_label = 'Wire diameter (mm)'
          Sketchup.vcb_value = @dia.to_s
        else
          Sketchup.status_text =
            "DRIVE  heading #{heading_label}  level #{@level}  hole #{format('%.1f', step_len.to_mm)} mm  |  " \
            "Up/W forward  Down/S back  Left/A Right/D turn 90 (Shift or , . = 45)  PgUp/E up  PgDn/Q down  " \
            "V via  G align  Backspace undo  Enter finish  |  #{@message}"
          Sketchup.vcb_label = 'Forward (holes or mm)'
          Sketchup.vcb_value = ''
        end
      end

      def scaled(vec, k)
        Geom::Vector3d.new(vec.x * k, vec.y * k, vec.z * k)
      end

      def dominant_axis(dir)
        axes = [Geom::Vector3d.new(1, 0, 0), Geom::Vector3d.new(0, 1, 0), Geom::Vector3d.new(0, 0, 1)]
        axes.max_by { |a| a.dot(dir).abs }
      end

      # --- drive mode -----------------------------------------------------

      def step_len
        (@pitch * @scale).mm
      end

      def level_step
        (@dia + @gap).mm
      end

      def lift_now
        @level * level_step
      end

      def rotate(vec, normal, degrees)
        tr = Geom::Transformation.rotation(Geom::Point3d.new(0, 0, 0), normal, degrees.degrees)
        vec.transform(tr).normalize
      end

      def start_run
        push_history
        @last_n = @tent_n
        @last_plane = [@cursor, @tent_n]
        @runs << Run.new(@tent_n, [@cursor], [0.0])
        @level = 0
        @heading = default_heading(@tent_n)
      end

      # First heading: the world axis (X first) that lies in the board plane.
      def default_heading(n)
        [[1, 0, 0], [0, 1, 0], [0, 0, 1]].each do |v|
          ax = Geom::Vector3d.new(*v)
          next if ax.dot(n).abs > 0.7

          return (ax - scaled(n, ax.dot(n))).normalize
        end
        dominant_axis(n)
      end

      # After a mouse click: face the way the last segment went.
      def sync_heading(run)
        return if run.pts.size < 2

        d = run.pts[-1] - run.pts[-2]
        d -= scaled(run.n, d.dot(run.n))
        @heading = d.normalize if d.length > 0.01.mm
      end

      # Snap the heading to the nearest board axis (X+, Y-, ...).
      def align_heading
        return unless drive_ready?

        n = @runs.last.n
        best = nil
        best_cos = -2.0
        [[1, 0, 0], [-1, 0, 0], [0, 1, 0], [0, -1, 0], [0, 0, 1], [0, 0, -1]].each do |v|
          a = Geom::Vector3d.new(*v)
          proj = a - scaled(n, a.dot(n))
          next if proj.length < 0.5

          proj = proj.normalize
          c = @heading.dot(proj)
          next unless c > best_cos

          best_cos = c
          best = proj
        end
        return unless best

        push_history
        @heading = best
        @driving = true
      end

      def heading_label
        return '' unless @heading

        { 'X+' => [1, 0, 0], 'X-' => [-1, 0, 0], 'Y+' => [0, 1, 0],
          'Y-' => [0, -1, 0], 'Z+' => [0, 0, 1], 'Z-' => [0, 0, -1] }.each do |name, v|
          return name if @heading.dot(Geom::Vector3d.new(*v)) > 0.98
        end
        'diagonal'
      end

      def drive_ready?
        return true unless @runs.empty?

        UI.beep
        @message = 'Click a start mark first, then drive with the keys.'
        false
      end

      def drive_forward(k)
        return unless drive_ready?
        return if k.zero?

        push_history
        run = @runs.last
        run.pts << (run.pts.last + scaled(@heading, step_len * k))
        run.lifts << lift_now
        @driving = true
        @message = ''
      end

      def drive_turn(degrees)
        return unless drive_ready?

        push_history
        @heading = rotate(@heading, @runs.last.n, degrees)
        @driving = true
        @message = ''
      end

      def drive_level(delta)
        return unless drive_ready?

        target = [@level + delta, 0].max
        return if target == @level

        push_history
        set_level(target)
        @driving = true
        @message = ''
      end

      # Rise / drop at the current spot. Consecutive level changes merge into
      # one vertical riser.
      def set_level(target)
        run = @runs.last
        @level = target
        lift = lift_now
        if run.pts.size >= 2 && (run.pts[-1] - run.pts[-2]).length < 0.01.mm
          run.lifts[-1] = lift
          if (run.lifts[-1] - run.lifts[-2]).abs < Hop::EPS
            run.pts.pop
            run.lifts.pop
          end
        else
          run.pts << run.pts.last
          run.lifts << lift
        end
      end

      def parse_forward(text)
        t = text.to_s.strip.tr(',', '.')
        if (m = t.match(/\A(-?\d+(?:\.\d+)?)\s*mm\z/i))
          return @pitch.positive? ? m[1].to_f / @pitch : nil
        end

        t.match?(/\A-?\d+(?:\.\d+)?\z/) ? t.to_f : nil
      end

      def turtle_tip
        run = @runs.last
        base = run.pts.last + scaled(run.n, @radius.mm + @lift.mm + lift_now)
        base + scaled(@heading, step_len)
      end

      # Green arrow at the end of the wire: where the next step will go.
      def draw_turtle(view)
        run = @runs.last
        n = run.n
        base = run.pts.last + scaled(n, @radius.mm + @lift.mm + lift_now)
        len = step_len
        tip = base + scaled(@heading, len)
        h1 = tip + scaled(rotate(@heading, n, 150), len * 0.3)
        h2 = tip + scaled(rotate(@heading, n, -150), len * 0.3)
        view.line_width = 3
        view.drawing_color = 'lime'
        view.draw_lines([base, tip, tip, h1, tip, h2])
        view.draw_points([tip], 10, 3, 'lime')
      end

      # --- undo history ---------------------------------------------------

      def push_history
        @history << [@runs.map { |r| Run.new(r.n, r.pts.dup, r.lifts.dup) }, @heading, @level, @driving]
        @history.shift if @history.size > HISTORY_LIMIT
      end

      def undo
        snap = @history.pop
        return unless snap

        @runs, @heading, @level, @driving = snap
        reset if @runs.empty?
        @message = 'Undone.'
      end

      # --- picking --------------------------------------------------------

      # The input point must not come from one of our own wires (their tube
      # vertices and faces would otherwise be snapped to and shift the route).
      def ip_usable?
        return false unless @ip.valid?

        @ip.instance_path.to_a.none? { |e| WireBuilder.wire?(e) }
      rescue StandardError
        true
      end

      # Normals (world space) of the faces the input point lies on or touches.
      def candidate_normals
        tr = @ip.transformation
        faces = []
        faces << @ip.face if @ip.face
        faces.concat(@ip.vertex.faces) if @ip.vertex
        faces.concat(@ip.edge.faces) if @ip.edge
        faces.map { |f| f.normal.transform(tr).normalize }
      rescue StandardError
        []
      end

      # Returns [normal facing the camera, first point of the wire].
      # The wire plane passes through the clicked MARK itself, so every wire
      # starts at the height of the marks, not at whatever face lies below.
      def start_plane(view, x, y, usable)
        dir = view.camera.direction
        unless usable
          return [nil, nil] unless @last_plane

          pt, ln = @last_plane
          n = ln.dot(dir) > 0 ? ln.reverse : ln
          return [n, Geom.intersect_line_plane(view.pickray(x, y), [pt, ln])]
        end

        cands = candidate_normals.select { |c| c.dot(dir).abs > 0.2 }
        n = @last_n && cands.find { |c| c.parallel?(@last_n) }
        n ||= cands.max_by { |c| c.dot(dir).abs }
        n ||= (@last_n && @last_n.dot(dir).abs > 0.2 ? @last_n : dominant_axis(dir))
        n = n.reverse if n.dot(dir) > 0

        pos = @ip.position
        face = @ip.face
        if !@snapped && face
          # Free click on a face (no mark): use that face's surface.
          tr = @ip.transformation
          if face.normal.transform(tr).parallel?(n)
            p0 = face.vertices.first.position.transform(tr)
            pos += scaled(n, -(pos - p0).dot(n))
          end
        end
        [n, match_plane(n, pos)]
      end

      # Wires already in the model remember the plane they were routed on.
      # A new wire starting within PLANE_TOL_MM of such a parallel plane joins
      # it, so all wires on one side of the board sit at the same height.
      def match_plane(n, pos)
        best = nil
        best_d = PLANE_TOL_MM.mm
        @planes.each do |pt, pn|
          next unless pn.parallel?(n)

          d = (pos - pt).dot(pn).abs
          next unless d < best_d

          best_d = d
          best = [pt, pn]
        end
        return pos unless best

        pt, pn = best
        pos + scaled(pn, -(pos - pt).dot(pn))
      end

      def update_cursor(view, x, y)
        usable = ip_usable?
        @snapped = usable && @ip.degrees_of_freedom.zero?
        if @runs.empty?
          @tent_n, p = start_plane(view, x, y, usable)
        else
          run = @runs.last
          base = run.pts.first
          if @snapped
            pos = @ip.position
            p = pos + scaled(run.n, -(pos - base).dot(run.n))
          else
            p = Geom.intersect_line_plane(view.pickray(x, y), [base, run.n]) || @cursor || base
          end
        end
        @cursor = @snap_only && !@snapped ? nil : p
      end

      # Wire passes through the board at the current point and continues on the other side.
      def add_via(view)
        push_history
        if @runs.empty?
          return unless @cursor

          @history.pop # start_run pushes its own snapshot
          start_run
        else
          run = @runs.last
          if !@driving && @cursor && @cursor.distance(run.pts.last) > 0.05.mm
            run.pts << @cursor
            run.lifts << lift_now
          end
        end
        set_level(0) if @level.positive?
        run = @runs.last
        exit_pt = match_plane(run.n.reverse, run.pts.last + scaled(run.n, -@board.mm))
        @runs << Run.new(run.n.reverse, [exit_pt], [0.0])
        @level = 0
        @message = 'Via added - routing on the other side.'
        update_cursor(view, @mx, @my)
      end

      # --- path -----------------------------------------------------------

      def empty_stats
        { hops: 0, tight: 0, rejected: [], log: [], cross: [] }
      end

      # Drops repeated points and points on a straight line at the same level,
      # so that a crossing is never split between two one-hole steps.
      def simplify(pts, lifts)
        np = []
        nl = []
        pts.each_with_index do |p, i|
          if np.any? && (p - np.last).length < 0.01.mm && (lifts[i] - nl.last).abs < Hop::EPS
            next
          end

          np << p
          nl << lifts[i]
        end
        return [np, nl] if np.size < 3

        rp = [np[0]]
        rl = [nl[0]]
        (1...(np.size - 1)).each do |i|
          same = (nl[i - 1] - nl[i]).abs < Hop::EPS && (nl[i] - nl[i + 1]).abs < Hop::EPS
          if same
            v1 = np[i] - rp.last
            v2 = np[i + 1] - np[i]
            next if v1.length > 1e-9 && v2.length > 1e-9 && v1.parallel?(v2) && v1.samedirection?(v2)
          end
          rp << np[i]
          rl << nl[i]
        end
        rp << np.last
        rl << nl.last
        [rp, rl]
      end

      # Final centre-line: offsets, hops over crossings, via segments.
      def build_path(extra)
        r = @radius.mm
        h0 = r + @lift.mm
        out = []
        stats = empty_stats
        @runs.each_with_index do |run, i|
          pts = run.pts.dup
          lifts = run.lifts.dup
          if extra && i == @runs.size - 1 && extra.distance(pts.last) > 0.05.mm
            pts << extra
            lifts << lift_now
          end
          pts, lifts = simplify(pts, lifts)
          seg, st = Hop.route(pts, run.n, h0, r, @obstacles, @gap.mm, @hop, lifts)
          stats[:hops] += st[:hops]
          stats[:tight] += st[:tight]
          stats[:rejected].concat(st[:rejected])
          stats[:log].concat(st[:log])
          stats[:cross].concat(st[:cross])
          out.concat(seg)
        end
        [out, stats]
      end

      def safe_path(extra)
        build_path(extra)
      rescue StandardError => e
        msg = "#{e.class}: #{e.message}"
        if msg != @last_error
          @last_error = msg
          puts "[PerfWire] path error: #{msg}"
          puts e.backtrace.first(3)
        end
        [[], empty_stats]
      end

      def finish
        path, stats = safe_path(nil)
        if path.size >= 2
          wire = WireBuilder.create(
            Sketchup.active_model, path,
            net: Settings.get('net'), color: Settings.get('color'),
            radius_mm: @radius, sides: @sides, extra_mm: @extra, scale: @scale,
            planes: @runs.map { |r| [r.pts.first, r.n] }
          )
          if wire
            @message = "Wire created (#{stats[:hops]} hop(s)" \
                       "#{stats[:tight].positive? ? ", #{stats[:tight]} tight - check it" : ''})."
            stats[:log].each { |m| puts "[PerfWire] #{m}" }
            @message += ' No other wires found to hop over.' if @hop && @obstacles.empty?
            refresh_obstacles
          end
        end
        reset
        update_status
        Sketchup.active_model.active_view.invalidate
      end
    end
  end
end
