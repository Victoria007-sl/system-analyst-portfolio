"""Учебный пример сравнения независимых выборок и анализа сопряжённости."""
import argparse

import pandas as pd
from scipy import stats


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('excel', help='Excel-файл с двумя числовыми выборками')
    parser.add_argument('--group1', default='Женщины')
    parser.add_argument('--group2', default='Мужчины')
    parser.add_argument('--categories', help='Необязательный файл CSV или SAV для таблицы сопряжённости')
    parser.add_argument('--row', default='position')
    parser.add_argument('--column', default='agerange')
    args = parser.parse_args()
    df = pd.read_excel(args.excel)
    a = pd.to_numeric(df[args.group1], errors='raise').dropna()
    b = pd.to_numeric(df[args.group2], errors='raise').dropna()
    if min(len(a), len(b)) < 2:
        parser.error('Для сравнения нужны минимум два наблюдения в каждой группе')
    for name, group in [(args.group1, a), (args.group2, b)]:
        print(f'{name}: n={len(group)}, среднее={group.mean():.3f}, медиана={group.median():.3f}')
        if len(group) >= 8 and group.nunique() > 1:
            print('Тест нормальности:', stats.normaltest(group))
        else:
            print('Тест нормальности пропущен: мало наблюдений или нет вариации')
    # Тест Уэлча не требует равенства дисперсий; тест Манна — Уитни
    # оценивает различия распределений, а не обязательно средних.
    print('t-тест Уэлча:', stats.ttest_ind(a, b, equal_var=False))
    print('Тест Манна — Уитни:', stats.mannwhitneyu(a, b, alternative='two-sided'))
    print('Уровень значимости: 0.05. Выбор теста зависит от предпосылок.')
    if args.categories:
        if args.categories.lower().endswith('.sav'):
            categories = pd.read_spss(args.categories)
        else:
            categories = pd.read_csv(args.categories)
        table = pd.crosstab(categories[args.row], categories[args.column])
        print('Таблица сопряжённости:\n', table)
        if min(table.shape) >= 2:
            chi2, p, dof, expected = stats.chi2_contingency(table)
            print(f'Хи-квадрат: {chi2:.3f}; p={p:.4g}; df={dof}')
            if (expected < 5).any():
                print('Внимание: есть малые ожидаемые частоты; интерпретировать с осторожностью.')


if __name__ == '__main__':
    main()
