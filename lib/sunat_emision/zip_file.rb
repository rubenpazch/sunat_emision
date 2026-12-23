module SunatEmision
  # A zip with one file, as SUNAT takes it. Written here because the streams of
  # rubyzip 3 leave the sizes for the end, and SUNAT reads them as an empty file
  # (error 2075). Its answers come with that same form and with folders.
  module ZipFile
    LOCAL = "PK\x03\x04".b.freeze
    CENTRAL = "PK\x01\x02".b.freeze
    FINISH = "PK\x05\x06".b.freeze
    DATE = 33 # 1980-01-01: the same content gives the same zip
    MAX_SIZE = 5 * 1024 * 1024

    class Damaged < Error; end

    module_function

    def pack(name, content)
      name = name.b
      content = content.b
      data = Zlib::Deflate.new(Zlib::BEST_COMPRESSION, -Zlib::MAX_WBITS).deflate(content, Zlib::FINISH)
      common = [ 20, 0, 8, 0, DATE, Zlib.crc32(content), data.bytesize, content.bytesize, name.bytesize, 0 ].pack("v5V3v2")
      local = LOCAL + common + name + data
      # No comment, first disk, no attributes, and it starts at 0
      central = CENTRAL + [ 20 ].pack("v") + common + [ 0, 0, 0, 0, 0 ].pack("v3V2") + name
      local + central + FINISH + [ 0, 0, 1, 1, central.bytesize, local.bytesize, 0 ].pack("v4V2v")
    end

    # @return [String, nil] the first file of that extension
    def unpack(zip, extension = ".xml")
      zip = zip.b
      finish = zip.rindex(FINISH) or raise Damaged, "La respuesta no es un ZIP"
      count, position = zip.byteslice(finish + 10, 10).unpack("vx4V")
      count.times do
        raise Damaged, "El ZIP está dañado" unless zip.byteslice(position, 4) == CENTRAL

        method, crc, packed, size, name_size, extra, comment, start = zip.byteslice(position, 46).unpack("x10vx4V3v3x8V")
        name = zip.byteslice(position + 46, name_size)
        return read(zip, start, packed, size, method, crc) if name.downcase.end_with?(extension)

        position += 46 + name_size + extra + comment
      end
      nil
    end

    def read(zip, start, packed, size, method, crc)
      raise Damaged, "El archivo del ZIP es demasiado grande" if size > MAX_SIZE

      name_size, extra = zip.byteslice(start + 26, 4).unpack("v2")
      data = zip.byteslice(start + 30 + name_size + extra, packed)
      content = method.zero? ? data : inflate(data)
      raise Damaged, "El ZIP está dañado" unless content.bytesize == size && Zlib.crc32(content) == crc

      content.force_encoding(Encoding::UTF_8)
    rescue Zlib::Error, TypeError, NoMethodError
      raise Damaged, "El ZIP está dañado"
    end

    # In pieces: what the zip says about its size may not be true
    def inflate(data)
      output = "".b
      inflater = Zlib::Inflate.new(-Zlib::MAX_WBITS)
      inflater.inflate(data) do |piece|
        output << piece
        raise Damaged, "El archivo del ZIP es demasiado grande" if output.bytesize > MAX_SIZE
      end
      output
    ensure
      inflater&.close
    end
  end
end
