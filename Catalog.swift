import Foundation

struct CatalogItem {
    let group: String
    let id: String
    let name: String
}

/// Строки вида «Группа|ИмяТипа|Название». Типы, которых нет в вашей версии iOS, пропускаются автоматически.
func parseCatalog(_ text: String) -> [CatalogItem] {
    text.split(separator: "\n").compactMap { line in
        let p = line.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
        return p.count == 3 ? CatalogItem(group: p[0], id: p[1], name: p[2]) : nil
    }
}

let quantityCatalog = """
Тело|BodyMass|Вес
Тело|BodyMassIndex|Индекс массы тела
Тело|BodyFatPercentage|Процент жира
Тело|LeanBodyMass|Сухая масса
Тело|Height|Рост
Тело|WaistCircumference|Обхват талии
Активность|StepCount|Шаги
Активность|DistanceWalkingRunning|Дистанция: ходьба и бег
Активность|FlightsClimbed|Пройдено этажей
Активность|ActiveEnergyBurned|Активные калории
Активность|BasalEnergyBurned|Калории покоя
Активность|AppleExerciseTime|Минуты упражнений
Активность|AppleStandTime|Минуты стоя
Активность|AppleMoveTime|Минуты движения
Активность|PhysicalEffort|Физическая нагрузка
Активность|WorkoutEffortScore|Оценка усилий тренировки
Активность|EstimatedWorkoutEffortScore|Расчётная оценка усилий
Активность|TimeInDaylight|Время на дневном свету
Активность|VO2Max|VO2 max
Активность|PushCount|Толчки (коляска)
Активность|DistanceWheelchair|Дистанция на коляске
Ходьба и бег|WalkingSpeed|Скорость ходьбы
Ходьба и бег|WalkingStepLength|Длина шага
Ходьба и бег|WalkingAsymmetryPercentage|Асимметрия ходьбы
Ходьба и бег|WalkingDoubleSupportPercentage|Двойная опора
Ходьба и бег|AppleWalkingSteadiness|Устойчивость при ходьбе
Ходьба и бег|SixMinuteWalkTestDistance|Тест шестиминутной ходьбы
Ходьба и бег|StairAscentSpeed|Скорость подъёма по лестнице
Ходьба и бег|StairDescentSpeed|Скорость спуска по лестнице
Ходьба и бег|RunningSpeed|Скорость бега
Ходьба и бег|RunningPower|Мощность бега
Ходьба и бег|RunningStrideLength|Длина шага при беге
Ходьба и бег|RunningVerticalOscillation|Вертикальные колебания
Ходьба и бег|RunningGroundContactTime|Время контакта с землёй
Спорт и вода|DistanceCycling|Дистанция на велосипеде
Спорт и вода|CyclingSpeed|Скорость на велосипеде
Спорт и вода|CyclingPower|Мощность на велосипеде
Спорт и вода|CyclingCadence|Каденс на велосипеде
Спорт и вода|CyclingFunctionalThresholdPower|Пороговая мощность
Спорт и вода|DistanceSwimming|Дистанция плавания
Спорт и вода|SwimmingStrokeCount|Гребки при плавании
Спорт и вода|DistanceRowing|Дистанция гребли
Спорт и вода|RowingSpeed|Скорость гребли
Спорт и вода|DistancePaddleSports|Дистанция на вёслах
Спорт и вода|PaddleSportsSpeed|Скорость на вёслах
Спорт и вода|DistanceSkatingSports|Дистанция на коньках
Спорт и вода|DistanceCrossCountrySkiing|Дистанция на лыжах
Спорт и вода|CrossCountrySkiingSpeed|Скорость на лыжах
Спорт и вода|DistanceDownhillSnowSports|Дистанция горных лыж
Спорт и вода|UnderwaterDepth|Глубина погружения
Спорт и вода|WaterTemperature|Температура воды
Сердце и организм|HeartRate|Пульс
Сердце и организм|RestingHeartRate|Пульс покоя
Сердце и организм|WalkingHeartRateAverage|Пульс при ходьбе
Сердце и организм|HeartRateVariabilitySDNN|HRV (SDNN)
Сердце и организм|HeartRateRecoveryOneMinute|Восстановление пульса за минуту
Сердце и организм|AtrialFibrillationBurden|Нагрузка мерцательной аритмии
Сердце и организм|OxygenSaturation|Кислород в крови
Сердце и организм|RespiratoryRate|Частота дыхания
Сердце и организм|BodyTemperature|Температура тела
Сердце и организм|BasalBodyTemperature|Базальная температура
Сердце и организм|AppleSleepingWristTemperature|Температура запястья во сне
Сердце и организм|AppleSleepingBreathingDisturbances|Нарушения дыхания во сне
Сердце и организм|BloodPressureSystolic|Давление верхнее
Сердце и организм|BloodPressureDiastolic|Давление нижнее
Сердце и организм|BloodGlucose|Глюкоза
Сердце и организм|InsulinDelivery|Инсулин
Сердце и организм|BloodAlcoholContent|Алкоголь в крови
Сердце и организм|NumberOfAlcoholicBeverages|Алкогольные напитки
Сердце и организм|ForcedVitalCapacity|Форсированная ЖЕЛ
Сердце и организм|ForcedExpiratoryVolume1|ОФВ1
Сердце и организм|PeakExpiratoryFlowRate|Пиковая скорость выдоха
Сердце и организм|ElectrodermalActivity|Электродермальная активность
Сердце и организм|PeripheralPerfusionIndex|Индекс перфузии
Сердце и организм|NumberOfTimesFallen|Падения
Сердце и организм|InhalerUsage|Использование ингалятора
Сердце и организм|UVExposure|УФ-излучение
Окружающая среда|EnvironmentalAudioExposure|Шум вокруг
Окружающая среда|HeadphoneAudioExposure|Громкость в наушниках
Окружающая среда|EnvironmentalSoundReduction|Шумоподавление наушников
Питание|DietaryEnergyConsumed|Съеденные калории
Питание|DietaryProtein|Белки
Питание|DietaryCarbohydrates|Углеводы
Питание|DietaryFatTotal|Жиры
Питание|DietaryFatSaturated|Насыщенные жиры
Питание|DietaryFatMonounsaturated|Мононенасыщенные жиры
Питание|DietaryFatPolyunsaturated|Полиненасыщенные жиры
Питание|DietaryCholesterol|Холестерин
Питание|DietaryFiber|Клетчатка
Питание|DietarySugar|Сахар
Питание|DietarySodium|Натрий
Питание|DietaryPotassium|Калий
Питание|DietaryCalcium|Кальций
Питание|DietaryIron|Железо
Питание|DietaryMagnesium|Магний
Питание|DietaryZinc|Цинк
Питание|DietaryPhosphorus|Фосфор
Питание|DietaryIodine|Йод
Питание|DietarySelenium|Селен
Питание|DietaryCopper|Медь
Питание|DietaryManganese|Марганец
Питание|DietaryChromium|Хром
Питание|DietaryMolybdenum|Молибден
Питание|DietaryChloride|Хлорид
Питание|DietaryVitaminA|Витамин A
Питание|DietaryVitaminB6|Витамин B6
Питание|DietaryVitaminB12|Витамин B12
Питание|DietaryVitaminC|Витамин C
Питание|DietaryVitaminD|Витамин D
Питание|DietaryVitaminE|Витамин E
Питание|DietaryVitaminK|Витамин K
Питание|DietaryThiamin|Тиамин (B1)
Питание|DietaryRiboflavin|Рибофлавин (B2)
Питание|DietaryNiacin|Ниацин (B3)
Питание|DietaryFolate|Фолаты
Питание|DietaryBiotin|Биотин
Питание|DietaryPantothenicAcid|Пантотеновая кислота
Питание|DietaryCaffeine|Кофеин
Питание|DietaryWater|Вода
"""

let categoryCatalog = """
События|MindfulSession|Медитация
События|HighHeartRateEvent|Высокий пульс
События|LowHeartRateEvent|Низкий пульс
События|IrregularHeartRhythmEvent|Нерегулярный ритм
События|LowCardioFitnessEvent|Низкая кардиовыносливость
События|AppleWalkingSteadinessEvent|Низкая устойчивость при ходьбе
События|EnvironmentalAudioExposureEvent|Громкий шум вокруг
События|HeadphoneAudioExposureEvent|Громкие наушники
События|HandwashingEvent|Мытьё рук
События|ToothbrushingEvent|Чистка зубов
События|SleepApneaEvent|Признаки апноэ сна
Цикл|MenstrualFlow|Менструация
Цикл|IntermenstrualBleeding|Межменструальные кровотечения
Цикл|OvulationTestResult|Тест на овуляцию
Цикл|CervicalMucusQuality|Цервикальная слизь
Цикл|SexualActivity|Половая активность
Цикл|Contraceptive|Контрацепция
Цикл|Pregnancy|Беременность
Цикл|PregnancyTestResult|Тест на беременность
Цикл|ProgesteroneTestResult|Тест на прогестерон
Цикл|Lactation|Лактация
Цикл|InfrequentMenstrualCycles|Редкие циклы
Цикл|IrregularMenstrualCycles|Нерегулярные циклы
Цикл|PersistentIntermenstrualBleeding|Постоянные межциклические кровотечения
Цикл|ProlongedMenstrualPeriods|Затяжные месячные
Цикл|BleedingAfterPregnancy|Кровотечение после беременности
Цикл|BleedingDuringPregnancy|Кровотечение при беременности
Симптомы|Headache|Головная боль
Симптомы|Fatigue|Усталость
Симптомы|Fever|Температура
Симптомы|Chills|Озноб
Симптомы|Nausea|Тошнота
Симптомы|Vomiting|Рвота
Симптомы|Diarrhea|Диарея
Симптомы|Constipation|Запор
Симптомы|Bloating|Вздутие
Симптомы|AbdominalCramps|Спазмы в животе
Симптомы|Heartburn|Изжога
Симптомы|Dizziness|Головокружение
Симптомы|Fainting|Обморок
Симптомы|Coughing|Кашель
Симптомы|ShortnessOfBreath|Одышка
Симптомы|ChestTightnessOrPain|Боль в груди
Симптомы|RapidPoundingOrFlutteringHeartbeat|Сильное сердцебиение
Симптомы|SkippedHeartbeat|Пропуски сердцебиения
Симптомы|SoreThroat|Боль в горле
Симптомы|RunnyNose|Насморк
Симптомы|SinusCongestion|Заложенность носа
Симптомы|Wheezing|Хрипы
Симптомы|LossOfSmell|Потеря обоняния
Симптомы|LossOfTaste|Потеря вкуса
Симптомы|GeneralizedBodyAche|Ломота в теле
Симптомы|LowerBackPain|Боль в пояснице
Симптомы|BreastPain|Боль в молочных железах
Симптомы|PelvicPain|Тазовая боль
Симптомы|HotFlashes|Приливы
Симптомы|NightSweats|Ночная потливость
Симптомы|MoodChanges|Перепады настроения
Симптомы|AppetiteChanges|Изменение аппетита
Симптомы|SleepChanges|Нарушения сна
Симптомы|MemoryLapse|Провалы в памяти
Симптомы|Acne|Акне
Симптомы|DrySkin|Сухость кожи
Симптомы|HairLoss|Выпадение волос
Симптомы|BladderIncontinence|Недержание мочи
Симптомы|VaginalDryness|Сухость влагалища
"""
