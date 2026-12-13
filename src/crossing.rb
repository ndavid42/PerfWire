# frozen_string_literal: true

module DaveTools
  module PerfWire
    # Automatic "one wire over the other" routing. The new wire is lifted
    # over any existing wire (or earlier part of itself) that it crosses
    # on the same side of the board. Stacks of wires (a wire over a wire over
    # a wire) are handled: the hop goes over the whole stack.
    module Hop
      Obstacle = Struct.new(:a, :b, :r)
      MIN = 0.1.mm
      EPS = 1e-6

      class << self
        attr_reader :wire_count
      end
      @wire_count = 0

      def self.mul(vec, k)
        Geom::Vector3d.new(vec.x * k, vec.y * k, vec.z * k)
      end

      def self.fmt(p)
        format('(%.1f, %.1f, %.1f)', p.x.to_mm, p.y.to_mm, p.z.to_mm)
      end

      # Returns [segments, planes] for every wire in the model, whichever
      # group or component it sits in. Everything is in world coordinates.
      # planes: [[point_on_plane, normal], ...] the wires were routed on.
      def self.existing(model)
        segs = []
        planes = []
        @wire_count = 0
        collect(model.entities, Geom::Transformation.new, segs, planes, 0, {})
        [segs, planes]
      end

      def self.collect(list, tr, segs, planes, depth, empty_defs)
        return if depth > 10

        list.each do |e|
          if WireBuilder.wire?(e)
            add_wire(e, tr * e.transformation, segs, planes)
          elsif e.is_a?(Sketchup::Group)
            collect(e.entities, tr * e.transformation, segs, planes, depth + 1, empty_defs)
          elsif e.is_a?(Sketchup::ComponentInstance)
            d = e.definition
            next if empty_defs[d]

            before = @wire_count
            collect(d.entities, tr * e.transformation, segs, planes, depth + 1, empty_defs)
            empty_defs[d] = true if @wire_count == before
          end
        end
      end

      def self.add_wire(g, tr, segs, planes)
        at = WireBuilder::ATTR
        flat = g.get_attribute(at, 'points_in')
        if flat
          r = g.get_attribute(at, 'radius_mm').to_f.mm
          pts = flat.each_slice(3).map { |x, y, z| Geom::Point3d.new(x, y, z).transform(tr) }
        else
          # Wires made by version 0.1.0 (world coordinates in mm).
          pm = g.get_attribute(at, 'points_mm')
          return unless pm

          r = (g.get_attribute(at, 'diameter_mm').to_f / 2.0).mm
          pts = pm.each_slice(3).map { |x, y, z| Geom::Point3d.new(x.mm, y.mm, z.mm) }
        end
        @wire_count += 1
        pts.each_cons(2) { |a, b| segs << Obstacle.new(a, b, r) }

        (g.get_attribute(at, 'planes_in') || []).each_slice(6) do |x, y, z, nx, ny, nz|
          p = Geom::Point3d.new(x, y, z).transform(tr)
          v = Geom::Vector3d.new(nx, ny, nz).transform(tr)
          planes << [p, v.normalize] if v.length > 1e-9
        end
      end

      # pts: points on the board plane (normal n). h0: wire centre height above
      # the plane. lifts (optional): extra height of every point (inches) - a
      # manual raise; a segment between points of different lift is a plain
      # riser, a segment between points of equal lift is hopped automatically.
      # Returns [centre-line points, stats].
      def self.route(pts, n, h0, r, existing, gap, enabled, lifts = nil)
        stats = { hops: 0, tight: 0, rejected: [], cross: [], log: [] }
        return [[], stats] if pts.empty?

        lift = ->(i) { lifts ? lifts[i].to_f : 0.0 }
        out = [pts[0] + mul(n, h0 + lift.call(0))]
        own = []
        (1...pts.size).each do |i|
          a = pts[i - 1]
          b = pts[i]
          la = lift.call(i - 1)
          lb = lift.call(i)
          obs = existing
          obs += own[0, i - 2].flatten if i >= 3
          seg =
            if enabled && (la - lb).abs < EPS
              segment(a, b, n, h0 + la, r, obs, gap, stats)
            else
              [b + mul(n, h0 + lb)]
            end
          own << ([out.last] + seg).each_cons(2).map { |p, q| Obstacle.new(p, q, r) }
          out.concat(seg)
        end
        [out, stats]
      end

      # Every place where the segment a->b crosses an obstacle (seen from above).
      def self.crossings(a, dir, w, n, len, obs, r, gap)
        list = []
        obs.each do |o|
          va = o.a - a
          vb = o.b - a
          c1 = va.dot(w)
          c2 = vb.dot(w)
          next unless c1 * c2 < 0

          dc = c1 - c2
          next if dc.abs < 1e-6

          k = c1 / dc
          s1 = va.dot(dir)
          s2 = vb.dot(dir)
          s = s1 + (k * (s2 - s1))
          next if s <= MIN || s >= len - MIN

          h1 = va.dot(n)
          h = h1 + (k * (vb.dot(n) - h1))
          need = o.r + r + gap
          sin = [dc.abs / Math.hypot(dc, s2 - s1), 0.3].max
          list << { s: s, pad: need / sin, h: h, need: need, o: o }
        end
        list
      end

      # Lowest height >= h0 at which the wire clears every member.
      def self.choose_height(h0, members)
        cands = ([h0] + members.map { |m| m[:h] + m[:need] }).sort
        ok = cands.find do |c|
          c >= h0 - EPS && members.all? { |m| (m[:h] - c).abs >= m[:need] - EPS }
        end
        ok || cands.last
      end

      def self.refit(k)
        k[:st] = k[:members].map { |m| m[:s] - m[:pad] }.min
        k[:en] = k[:members].map { |m| m[:s] + m[:pad] }.max
      end

      # Groups crossings into hops. A hop starts from every crossing that
      # collides at the base height, then grows to take in every wire lying
      # under its plateau or ramps, until the chosen height clears them all.
      def self.plan(cr, h0)
        rel = cr.select { |m| m[:h] > h0 - m[:need] + EPS }
        seeds = rel.select { |m| (m[:h] - h0).abs < m[:need] - EPS }
        return [] if seeds.empty?

        clusters = seeds.map { |m| { members: [m] } }
        clusters.each { |k| refit(k) }
        12.times do
          changed = false
          clusters.each do |k|
            k[:h] = choose_height(h0, k[:members])
            ramp = k[:h] - h0
            rel.each do |m|
              next if k[:members].include?(m)
              next unless m[:s] + m[:pad] > k[:st] - ramp && m[:s] - m[:pad] < k[:en] + ramp

              k[:members] << m
              refit(k)
              changed = true
            end
          end
          merged = []
          clusters.sort_by { |k| k[:st] }.each do |k|
            last = merged.last
            if last && (k[:st] - last[:en]) < (last[:h] - h0) + (k[:h] - h0)
              last[:members] |= k[:members]
              refit(last)
              last[:h] = choose_height(h0, last[:members])
              changed = true
            else
              merged << k
            end
          end
          clusters = merged
          break unless changed
        end
        clusters.each { |k| k[:h] = choose_height(h0, k[:members]) }
        clusters.sort_by { |k| k[:st] }
      end

      def self.segment(a, b, n, h0, r, obs, gap, stats)
        len = a.distance(b)
        end_pt = b + mul(n, h0)
        return [end_pt] if len < MIN

        dir = a.vector_to(b).normalize
        w = n.cross(dir)
        return [end_pt] if w.length < 1e-6

        w = w.normalize
        clusters = plan(crossings(a, dir, w, n, len, obs, r, gap), h0)
        return [end_pt] if clusters.empty?

        out = []
        clusters.each do |k|
          d = k[:h] - h0
          next unless d > EPS

          st = [k[:st], 0.0].max
          en = [k[:en], len].min
          ra = [d, st].min
          rb = [d, len - en].min
          stats[:hops] += 1
          stats[:tight] += 1 if ra < d * 0.5 || rb < d * 0.5
          k[:members].each do |m|
            stats[:cross] << (a + mul(dir, m[:s])) if (m[:h] - h0).abs < m[:need] - EPS
          end
          m0 = k[:members].first
          stats[:log] << format(
            'hop over %d wire(s) near %.1f mm of a %.1f mm segment (first: %s -> %s, ' \
            'centre %.1f mm above plane); this wire at %.1f mm, hop lift %.1f mm',
            k[:members].size, ((k[:st] + k[:en]) / 2.0).to_mm, len.to_mm,
            fmt(m0[:o].a), fmt(m0[:o].b), m0[:h].to_mm, h0.to_mm, d.to_mm
          )
          out << (a + mul(dir, st - ra) + mul(n, h0)) if ra > MIN
          out << (a + mul(dir, st) + mul(n, h0 + d))
          out << (a + mul(dir, en) + mul(n, h0 + d))
          out << (a + mul(dir, en + rb) + mul(n, h0)) if rb > MIN
        end
        out << end_pt
      end
    end
  end
end
