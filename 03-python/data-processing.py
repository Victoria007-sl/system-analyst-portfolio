"""Учебный пример обработки и анализа числовых данных (CSV)."""
import argparse
from pathlib import Path

import matplotlib.pyplot as plt
import pandas as pd
import seaborn as sns
from scipy.stats import normaltest


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('csv', help='Путь к CSV-файлу с заголовками')
    parser.add_argument('--column', help='Числовой столбец для анализа выбросов')
    parser.add_argument('--output', default='results-processing')
    args = parser.parse_args()

    df = pd.read_csv(args.csv)
    out = Path(args.output)
    out.mkdir(parents=True, exist_ok=True)
    print('Размер:', df.shape)
    df.info()
    print('Пропуски:\n', df.isna().sum())
    print('Количество уникальных значений:\n', df.nunique())
    numeric = df.select_dtypes(include='number')
    if numeric.empty or not numeric.notna().any().any():
        parser.error('Нет числовых данных для анализа')
    # Заполняем числовые пропуски медианой; исходный набор не меняем.
    cleaned = df.copy()
    cleaned[numeric.columns] = numeric.fillna(numeric.median())
    cleaned.to_csv(out / 'cleaned.csv', index=False)
    print('Описательные статистики:\n', numeric.describe())
    column = args.column or next(c for c in numeric if numeric[c].notna().any())
    if column not in numeric or numeric[column].dropna().empty:
        parser.error('Выберите непустой числовой столбец')
    values = numeric[column].dropna()
    q1, q3 = values.quantile([0.25, 0.75])
    iqr = q3 - q1
    # Стандартное правило 1,5 межквартильного размаха.
    outliers = (values < q1 - 1.5 * iqr) | (values > q3 + 1.5 * iqr)
    print(f'Потенциальные выбросы в {column}: {outliers.sum()}')
    if len(values) >= 8 and values.nunique() > 1:
        print('Тест нормальности:', normaltest(values))
    plt.hist(values, bins="auto")
    plt.title(column)
    plt.tight_layout()
    plt.savefig(out / 'distribution.png')
    plt.close()
    corr = numeric.corr(method='pearson')
    corr.to_csv(out / 'correlation.csv')
    sns.heatmap(corr, annot=True, fmt='.2f', vmin=-1, vmax=1, cmap='coolwarm')
    plt.tight_layout()
    plt.savefig(out / 'correlation.png')
    plt.close()


if __name__ == '__main__':
    main()
