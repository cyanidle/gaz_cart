/// Chrome strings for the web tuner, in both languages — the web counterpart
/// of qml/Tr/Tr.qml. The tables are pushed into the page context's l10n store
/// at construction, so every binding that calls the built-in qsTr(key) (which
/// bottoms out in context.tr) resolves through them, and switching
/// context.language re-labels the whole page at once — the same fan-out the Tr
/// singleton gives the desktop windows. The model text (parameter names,
/// units, hover help, status lines) arrives from Lua already localized, so
/// only the page chrome lives here. Russian is the default, like everywhere
/// else in the GUI.
///
/// The multi-argument formatting (%1..%9, more than the single %N the
/// built-in tr replaces) stays in tf() for the imperative call sites —
/// handlers and canvas redraws, which do not need bindings.
Object {
	id: table;

	/// Plain tables, kept for tf() and the tests/i18n.lua parity check.
	property var ru;
	property var en;

	constructor: {
		this.ru = {
			window_tune: "gaz_cart — настройка (браузер)",

			lang_ru: "РУ",
			lang_en: "EN",

			unit_rad_s: "рад/с",
			unit_v: "В",
			chart_speed: "Скорость — задание и факт",
			series_actual: "факт",
			series_target: "задание",

			tune_source_can: "Пульт по CAN (сервисный канал) — колесо %1",
			tune_target_speed: "Задание скорости",
			tune_target_status: "Задание %1 рад/с",
			tune_direct_voltage: "Прямое напряжение",
			tune_direct_status: "Прямое напряжение %1 В (разомкнутый контур)",
			tune_voltage_range: "Диапазон напряжения",
			tune_reset: "Сброс",
			tune_reset_status: "Задания обнулены (параметры сохранены)",
			tune_calibrate: "Калибровка R/L",
			tune_driver_reset: "Сброс драйвера",
			tune_readback: "Прочитать из модуля",
			tune_counters: "Счётчики",
			tune_trace_arm: "Взвести трассу",
			tune_trace_dump: "Снять трассу",
			tune_sent: "Отправлено %1 = %2 %3",
			tune_no_telemetry: "(телеметрии пока нет)",
			window_diag: "Диагностика",
			diag_serial_only: "Счётчики и трасса живут на стендовом serial-канале: сервисный канал отдаёт только снимок состояния колёс",
			diag_output: "Вывод модуля",
			diag_log_path: "Файл записи",
			diag_log_start: "Начать запись",
			diag_log_stop: "Закончить запись",
			tune_hint: "Двигайте ползунок (или введите значение и нажмите Enter), чтобы применить. Наведите на имя параметра — появится описание и эскиз.",
			conn_connecting: "подключение…",
			conn_closed: "нет связи с тележкой",

			help_title: "%1  [%2]",
			help_overshoot: "перерегулирование растёт с Kp",
			help_integral: "интеграл: медленнее, накапливается",
			help_derivative: "Kd гасит подход",
			help_filtered: "отфильтровано (плавнее, %1 % диапазона)",
			help_steeper: "круче — быстрее подход",
			help_trip_level: "уровень срабатывания %1 шкалы",
			help_window: "окно %1 % — надо продержаться выше линии",
			help_ceiling: "потолок %1",
			help_driving: "разгон",
			help_braking: "торможение ≤ %1 %",
			help_stall_zone: "зона застоя ниже линии",
			help_no_sketch: "(для «%1» нет эскиза)",
		}
		this.en = {
			window_tune: "gaz_cart — tune (browser)",

			lang_ru: "RU",
			lang_en: "EN",

			unit_rad_s: "rad/s",
			unit_v: "V",
			chart_speed: "Speed — target vs actual",
			series_actual: "actual",
			series_target: "target",

			tune_source_can: "Cart over CAN (service channel) — wheel %1",
			tune_target_speed: "Target speed",
			tune_target_status: "Target %1 rad/s",
			tune_direct_voltage: "Direct voltage",
			tune_direct_status: "Direct voltage %1 V (open loop)",
			tune_voltage_range: "Voltage range",
			tune_reset: "Reset",
			tune_reset_status: "Set-points zeroed (parameters kept)",
			tune_calibrate: "Calibrate R/L",
			tune_driver_reset: "Driver reset",
			tune_readback: "Read from module",
			tune_counters: "Counters",
			tune_trace_arm: "Trace arm",
			tune_trace_dump: "Trace dump",
			tune_sent: "Sent %1 = %2 %3",
			tune_no_telemetry: "(no telemetry yet)",
			window_diag: "Diagnostics",
			diag_serial_only: "Counters and the loop trace live on the serial bench channel; the service channel carries a wheel-state snapshot only",
			diag_output: "Module output",
			diag_log_path: "Record to",
			diag_log_start: "Start recording",
			diag_log_stop: "Stop recording",
			tune_hint: "Drag a slider (or type a value and press Enter) to apply. Hover a parameter's name to see what it does.",
			conn_connecting: "connecting…",
			conn_closed: "no link to the cart",

			help_title: "%1  [%2]",
			help_overshoot: "overshoot grows with Kp",
			help_integral: "integral: slower, winds up",
			help_derivative: "Kd damps the approach",
			help_filtered: "filtered (smoother, %1% of range)",
			help_steeper: "steeper = faster approach",
			help_trip_level: "trip level %1 of scale",
			help_window: "window %1% — must stay above the line",
			help_ceiling: "ceiling %1",
			help_driving: "driving",
			help_braking: "braking ≤ %1%",
			help_stall_zone: "stall zone below the line",
			help_no_sketch: "(no sketch for '%1')",
		}

		/// The built-in context.tr looks the text up in l10n[lang][text] and
		/// expects { context: translation } — wrap every entry accordingly.
		var wrap = function(src) {
			var out = {}
			for (var key in src)
				out[key] = { "": src[key] }
			return out
		}
		var ctx = this._context
		ctx.updateL10n("ru", wrap(this.ru))
		ctx.updateL10n("en", wrap(this.en))
		if (!ctx.language)
			ctx.language = "ru"
	}

	/// Look one key up in the current language — for imperative call sites.
	function t(key) {
		var lang = this._context.language === "en" ? this.en : this.ru
		var text = lang[key]
		if (text === undefined)
			text = this.en[key]
		return text !== undefined ? text : key
	}

	/// t() with %1..%9 replaced by the arguments (a list or a single value).
	/// The built-in tr replaces only the first placeholder, so the help
	/// sketches and the "sent" line (two and three arguments) come here.
	function tf(key, args) {
		var text = this.t(key)
		if (args === undefined)
			return text
		var list = Array.isArray(args) ? args : [args]
		for (var i = 0; i < list.length; i++)
			text = text.replace("%" + (i + 1), String(list[i]))
		return text
	}
}
