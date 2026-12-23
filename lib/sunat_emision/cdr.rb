module SunatEmision
  # The answer of SUNAT to a receipt («constancia de recepción»)
  class Cdr
    REJECTS = (2000..3999)

    attr_reader :xml

    # @param zip [String] as it came
    def self.from_zip(zip)
      xml = ZipFile.unpack(zip) or raise ZipFile::Damaged, "La respuesta de SUNAT no trae su constancia"
      new(xml)
    end

    def initialize(xml)
      @xml = xml
      @document = Nokogiri::XML(xml)
      raise ZipFile::Damaged, "La constancia de SUNAT no se puede leer" if code.nil?
    end

    def code = text("ResponseCode")
    def description = text("Description")
    # Accepted, but something should be corrected in the next ones
    def observations = @document.xpath("//*[local-name()='Note']").map { |note| note.text.strip }
    # What it answers about: «F001-12»
    def reference = text("ReferenceID")

    # From 4000 on SUNAT accepts it with observations
    def status
      return "accepted" if code.to_i.zero? || code.to_i >= 4000

      "rejected"
    end

    private

    def text(name) = @document.at_xpath("//*[local-name()='DocumentResponse']//*[local-name()='#{name}']")&.text&.strip
  end
end
