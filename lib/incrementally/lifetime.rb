# frozen_string_literal: true

module Incrementally
  class Lifetime
    NAME = Module.instance_method(:name)
    INHERITS = Module.instance_method(:<=)
    SINGLETON = Kernel.instance_method(:singleton_class)
    BASES = %w[Object SimpleDelegator ActionController::Base ActionController::API
               ActionMailer::Base ActiveJob::Base ActiveRecord::Base].freeze

    def self.short_name(target)
      NAME.bind_call(target)&.split('::')&.last
    end

    def initialize(usages = {})
      @targets = {}
      @sources = {}
      @usages = usages
      @results = {}
      @known = {}.compare_by_identity
      @index = Hash.new { |index, name| index[name] = {} }
      @words = {}
      @unindexed = {}
      @named = {}
    end

    def record(path, file)
      @targets[path] = file.target
      @sources[path] = file.source
      @known[file.target] = true
      @unindexed[path] = true
      @results.clear
    end

    def short?(target)
      return @results[target] if @results.key?(target)

      @results[target] = check(target)
    end

    private

    def check(target)
      index_sources
      pending = [target]
      seen = {}.compare_by_identity

      while (current = pending.shift)
        next if seen[current]
        return false if @results[current] == false
        next if @results[current]

        seen[current] = true
        return false if extended?(current)

        hosts = @known.each_key.select { |host| host.is_a?(Class) && INHERITS.bind_call(host, current) }
        return false unless hosts.all? { |host| request_scoped?(host) }

        names = [current, *hosts].filter_map { |host| self.class.short_name(host) }.uniq
        names.flat_map { |name| @index.key?(name) ? @index[name].keys : [] }.uniq.each do |path|
          usage = usage_for(path)
          return false if names.any? { |name| usage.retained.include?(name) }

          usage.held.each do |holder, receivers|
            next if names.include?(holder) || (receivers & names).empty?

            owners = @named[holder]
            return false unless owners

            pending.concat(owners)
          end
        end
      end

      seen.each_key { |checked| @results[checked] = true }
      true
    end

    def index_sources
      return if @unindexed.empty?

      @named = @known.each_key.group_by { |target| self.class.short_name(target) }
      @unindexed.each_key do |path|
        @words[path]&.each { |word| @index[word].delete(path) }
        @words[path] = @sources[path].scan(/[A-Z]\w*/n).uniq.each { |word| @index[word][path] = true }
      end
      @unindexed.clear
    end

    def usage_for(path)
      source = @sources[path]
      usage = @usages[path]
      return usage if usage && usage.source == source

      @usages[path] = Usage.new(source)
    end

    def extended?(target)
      return false if target.is_a?(Class)

      INHERITS.bind_call(SINGLETON.bind_call(target), target) ||
        @known.each_key.any? { |host| INHERITS.bind_call(SINGLETON.bind_call(host), target) }
    end

    def request_scoped?(host)
      return false if defined?(::Singleton) && INHERITS.bind_call(host, ::Singleton)

      base = host
      base = base.superclass while base && @known[base]
      BASES.include?(base && NAME.bind_call(base))
    end

    class Usage < Prism::Visitor
      STORES = %i[[]= << push append unshift prepend add store concat fetch compute_if_absent].freeze
      CREATORS = %i[new instance allocate].freeze

      attr_reader :retained, :held, :source

      def initialize(source)
        @source = source
        @retained = []
        @held = {}
        @classes = []
        @scope = :body
        @class_calls = []
        visit(Prism.parse(source).value)
        @retained.concat(@class_calls) if @class_state
        @retained.uniq!
      end

      def visit_class_node(node)
        inside(node.constant_path) { super }
      end

      def visit_module_node(node)
        inside(node.constant_path) { super }
      end

      def visit_singleton_class_node(node)
        previous = @singleton
        @singleton = true
        super
      ensure
        @singleton = previous
      end

      def visit_def_node(node)
        previous = @scope
        @scope = node.receiver || @singleton || previous == :block ? :class : :instance
        super
      ensure
        @scope = previous
      end

      def visit_call_node(node)
        if @scope == :body
          outer = @declaring
          retain(node.arguments) unless outer
          @declaring = true
          previous = @scope
          @scope = :block if node.block
        elsif @scope == :class
          @class_calls.concat(receiver_names(node))
        end

        if STORES.include?(node.name) && shared?(node.receiver)
          retain(node.arguments)
          retain(node.block)
        end
        super
      ensure
        if previous
          @scope = previous
          @declaring = outer
        end
      end

      def visit_constant_write_node(node)
        retain(node.value)
        super
      end

      alias visit_constant_path_write_node visit_constant_write_node
      alias visit_constant_or_write_node visit_constant_write_node
      alias visit_constant_path_or_write_node visit_constant_write_node
      alias visit_class_variable_write_node visit_constant_write_node
      alias visit_class_variable_or_write_node visit_constant_write_node
      alias visit_global_variable_write_node visit_constant_write_node
      alias visit_global_variable_or_write_node visit_constant_write_node

      def visit_index_or_write_node(node)
        retain(node.value) if shared?(node.receiver)
        super
      end

      def visit_instance_variable_write_node(node)
        if @scope == :instance
          (@held[@classes.last] ||= []).concat(receivers(node.value))
        else
          @class_state = true
          retain(node.value)
        end
        super
      end

      alias visit_instance_variable_or_write_node visit_instance_variable_write_node

      def visit_instance_variable_read_node(_node)
        @class_state = true unless @scope == :instance
      end

      def visit_class_variable_read_node(_node)
        @class_state = true
      end

      private

      def inside(path)
        scope = @scope
        singleton = @singleton
        @scope = :body
        @singleton = false
        @classes.push(path.respond_to?(:name) ? path.name.to_s : nil)
        yield
      ensure
        @classes.pop
        @singleton = singleton
        @scope = scope
      end

      def shared?(node)
        node = node.receiver while node.is_a?(Prism::CallNode) && node.receiver
        node.is_a?(Prism::ConstantReadNode) || node.is_a?(Prism::ConstantPathNode) ||
          node.is_a?(Prism::GlobalVariableReadNode) || node.is_a?(Prism::ClassVariableReadNode)
      end

      def retain(node)
        @retained.concat(receivers(node))
      end

      def receivers(node)
        names = []
        pending = [node].compact
        until pending.empty?
          current = pending.pop
          next if current.is_a?(Prism::LambdaNode)

          names.concat(receiver_names(current)) if current.is_a?(Prism::CallNode)
          pending.concat(current.compact_child_nodes)
        end
        names
      end

      def receiver_names(call)
        receiver = call.receiver
        case receiver
        when Prism::ConstantReadNode, Prism::ConstantPathNode
          [receiver.name.to_s]
        when nil, Prism::SelfNode
          CREATORS.include?(call.name) ? @classes.last(1).compact : []
        else
          []
        end
      end
    end
  end
end
