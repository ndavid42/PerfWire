# frozen_string_literal: true

module DaveTools
  module PerfWire
    module WireBuilder
      ATTR = 'DaveTools_PerfWire'
      TAG_NAME = 'PerfWire'
      MIN_SEG = 0.1.mm

      # Drops duplicate points and points that lie on a straight line.
      def self.clean_points(pts)
        out = []
        pts.each { |p| out << p if out.empty? || p.distance(out.last) > MIN_SEG }
        return out if out.size < 3

        res = [out.first]
        (1...(out.size - 1)).each do |i|
          v1 = res.last.vector_to(out[i])
          v2 = out[i].vector_to(out[i + 1])
          next if v1.parallel?(v2) && v1.samedirection?(v2)

          res << out[i]
        end
        res << out.last
        res
      end

      def self.tag(model)
        model.layers[TAG_NAME] || model.layers.add(TAG_NAME)
      end

      def self.material(model, color_name)
        name = "PerfWire #{color_name}"
        m = model.materials[name] || model.materials.add(name)
        m.color = Sketchup::Color.new(*Settings.rgb(color_name))
        m
      end

      # world_pts: wire centre-line in world coordinates (includes vias and hops).
      # radius_mm and the lengths are in model millimetres.
      # planes: [[point_on_plane, normal], ...] in world coordinates, one per run.
      def self.create(model, world_pts, net:, color:, radius_mm:, sides:, extra_mm:, scale:, planes: [])
        world = clean_points(world_pts)
        return nil if world.size < 2
        return nil unless world.all? { |p| [p.x, p.y, p.z].all?(&:finite?) }

        et = model.edit_transform
        inv = et.inverse
        # If the group being edited is scaled, shrink the tube so that it
        # still has the requested size in the model.
        sc = et.xscale
        sc = 1.0 if sc < 1e-6
        pts = world.map { |p| p.transform(inv) }
        planes_in = planes.flat_map do |pt, nv|
          lp = pt.transform(inv)
          ln = nv.transform(inv)
          ln = ln.normalize if ln.length > 1e-9
          [lp.x, lp.y, lp.z, ln.x, ln.y, ln.z]
        end
        length_mm = 0.0
        world.each_cons(2) { |a, b| length_mm += a.distance(b).to_mm }

        model.start_operation('Create wire', true)
        begin
          g = model.active_entities.add_group
          build_tube(g.entities, pts, radius_mm.to_f.mm / sc, sides)
          g.name = net.to_s.empty? ? 'Wire' : "Wire #{net}"
          g.layer = tag(model)
          g.material = material(model, color)
          g.set_attribute(ATTR, 'is_wire', true)
          g.set_attribute(ATTR, 'net', net.to_s)
          g.set_attribute(ATTR, 'color', color)
          g.set_attribute(ATTR, 'radius_mm', radius_mm.to_f)
          g.set_attribute(ATTR, 'diameter_mm', radius_mm.to_f * 2.0)
          g.set_attribute(ATTR, 'planes_in', planes_in)
          g.set_attribute(ATTR, 'segments', world.size - 1)
          g.set_attribute(ATTR, 'length_model_mm', length_mm.round(3))
          g.set_attribute(ATTR, 'model_scale', scale.to_f)
          g.set_attribute(ATTR, 'extra_mm', extra_mm.to_f)
          # Centre-line in the group's own coordinates (inches), used for hop-over.
          g.set_attribute(ATTR, 'points_in', pts.flat_map { |p| [p.x, p.y, p.z] })
          model.commit_operation
          g
        rescue StandardError => e
          model.abort_operation
          UI.messagebox("PerfWire: could not create the wire.\n#{e.message}")
          nil
        end
      end

      # Follow-me with a fat profile on very short or sharply reversing
      # segments makes self-intersecting geometry, which SketchUp handles
      # badly. Such paths are built from separate cylinders instead.
      def self.followme_safe?(pts, radius)
        return false if pts.size < 2 || pts.size > 80
        return false unless pts.all? { |p| [p.x, p.y, p.z].all?(&:finite?) }

        pts.each_cons(2) { |a, b| return false if a.distance(b) < radius * 0.5 }
        pts.each_cons(3) do |a, b, c|
          v1 = (b - a).normalize
          v2 = (c - b).normalize
          return false if v1.dot(v2) < -0.5
        end
        true
      end

      def self.build_tube(ents, pts, radius, sides)
        unless followme_safe?(pts, radius)
          puts '[PerfWire] tight or sharp path - building this wire from separate cylinders'
          segment_cylinders(ents, pts, radius, sides)
          return soften(ents)
        end

        edges = ents.add_edges(pts)
        dir = pts[0].vector_to(pts[1])
        circle = ents.add_circle(pts[0], dir, radius, sides)
        face = ents.add_face(circle)
        raise 'profile face failed' unless face
        raise 'follow-me failed' unless face.followme(edges)

        edges.each { |e| e.erase! if e.valid? && e.faces.empty? }
        soften(ents)
      rescue StandardError
        # Fallback: one plain cylinder per segment.
        ents.clear!
        segment_cylinders(ents, pts, radius, sides)
        soften(ents)
      end

      def self.soften(ents)
        ents.grep(Sketchup::Edge).each do |e|
          next unless e.faces.size == 2

          next unless e.faces[0].normal.angle_between(e.faces[1].normal) < 35.degrees

          e.soft = true
          e.smooth = true
        end
      end

      def self.ring(center, u, v, radius, sides)
        (0...sides).map do |i|
          t = 2.0 * Math::PI * i / sides
          c = Math.cos(t) * radius
          s = Math.sin(t) * radius
          Geom::Point3d.new(center.x + (u.x * c) + (v.x * s),
                            center.y + (u.y * c) + (v.y * s),
                            center.z + (u.z * c) + (v.z * s))
        end
      end

      def self.segment_cylinders(ents, pts, radius, sides)
        pts.each_cons(2) do |a, b|
          u, v = a.vector_to(b).axes
          u = u.normalize
          v = v.normalize
          ra = ring(a, u, v, radius, sides)
          rb = ring(b, u, v, radius, sides)
          sides.times do |i|
            j = (i + 1) % sides
            ents.add_face(ra[i], ra[j], rb[j], rb[i])
          end
          ents.add_face(ra)
          ents.add_face(rb)
        end
      end

      def self.wire?(e)
        e.is_a?(Sketchup::Group) && e.get_attribute(ATTR, 'is_wire') ? true : false
      end

      def self.all_wires(model)
        out = []
        collect(model.entities, out, 0)
        out
      end

      def self.collect(list, out, depth)
        return if depth > 12

        list.each do |e|
          if wire?(e)
            out << e
          elsif e.is_a?(Sketchup::Group)
            collect(e.entities, out, depth + 1)
          elsif e.is_a?(Sketchup::ComponentInstance)
            collect(e.definition.entities, out, depth + 1)
          end
        end
      end

      def self.restyle(model, wires, net:, color:)
        model.start_operation('Edit wires', true)
        wires.each do |g|
          g.set_attribute(ATTR, 'net', net.to_s)
          g.set_attribute(ATTR, 'color', color)
          g.name = net.to_s.empty? ? 'Wire' : "Wire #{net}"
          g.material = material(model, color)
        end
        model.commit_operation
      end
    end
  end
end
