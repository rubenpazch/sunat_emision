module SunatEmision
  # «CIENTO VEINTE CON 50/100 SOLES»: the legend SUNAT asks for (catalog 52, 1000)
  module AmountInWords
    UNITS = %w[CERO UNO DOS TRES CUATRO CINCO SEIS SIETE OCHO NUEVE DIEZ ONCE DOCE TRECE CATORCE QUINCE
               DIECISÉIS DIECISIETE DIECIOCHO DIECINUEVE VEINTE VEINTIUNO VEINTIDÓS VEINTITRÉS VEINTICUATRO
               VEINTICINCO VEINTISÉIS VEINTISIETE VEINTIOCHO VEINTINUEVE].freeze
    TENS = { 3 => "TREINTA", 4 => "CUARENTA", 5 => "CINCUENTA", 6 => "SESENTA", 7 => "SETENTA", 8 => "OCHENTA", 9 => "NOVENTA" }.freeze
    HUNDREDS = %w[_ CIENTO DOSCIENTOS TRESCIENTOS CUATROCIENTOS QUINIENTOS SEISCIENTOS SETECIENTOS OCHOCIENTOS NOVECIENTOS].freeze

    CURRENCIES = { "PEN" => "SOLES", "USD" => "DÓLARES AMERICANOS" }.freeze

    module_function

    def call(amount, currency = "PEN")
      whole, cents = (BigDecimal(amount.to_s) * 100).round.divmod(100)
      format("%s CON %02d/100 %s", words(whole), cents, CURRENCIES.fetch(currency))
    end

    def words(number)
      return UNITS[number] if number < 30
      return join(TENS[number / 10], number % 10, " Y ") if number < 100
      return "CIEN" if number == 100
      return join(HUNDREDS[number / 100], number % 100) if number < 1000
      return join(number < 2000 ? "MIL" : "#{short(number / 1000)} MIL", number % 1000) if number < 1_000_000

      millions = number / 1_000_000
      join(millions == 1 ? "UN MILLÓN" : "#{short(millions)} MILLONES", number % 1_000_000)
    end

    # Before MIL and MILLONES: «veintiún mil», «treinta y un mil»
    def short(number)
      words(number).sub(/VEINTIUNO\z/, "VEINTIÚN").sub(/UNO\z/, "UN")
    end

    def join(head, rest, separator = " ")
      rest.zero? ? head : "#{head}#{separator}#{words(rest)}"
    end
  end
end
