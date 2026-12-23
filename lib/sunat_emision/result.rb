module SunatEmision
  # What came of sending or asking for a receipt. status:
  #   accepted  SUNAT has it (maybe with observations)
  #   rejected  it will never be accepted as it is
  #   sent      the provider has it and SUNAT has not answered: ask later with `check`
  #   not_found nobody has it
  Result = Struct.new(:status, :code, :message, :observations, :digest, :ticket, :xml, :cdr, keyword_init: true) do
    def initialize(observations: [], **values)
      super
    end

    %w[accepted rejected sent not_found].each { |name| define_method(:"#{name}?") { status == name } }

    # A rejected receipt whose number can still be used, once it is corrected:
    # SUNAT did not register it. With any other rejection the number is spent.
    def number_reusable?
      rejected? && (1000..1999).cover?(code.to_i) && !%w[1032 1033].include?(code)
    end

    # Without the files, which are long
    def inspect
      "#<SunatEmision::Result #{status} #{code} #{message.inspect}#{" observaciones=#{observations.size}" if observations.any?}>"
    end
  end
end
