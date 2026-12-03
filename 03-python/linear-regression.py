"""Учебный пример линейной регрессии на числовых показателях из Excel."""
import argparse
from pathlib import Path

import matplotlib.pyplot as plt
import pandas as pd
import seaborn as sns
from sklearn.linear_model import LinearRegression
from sklearn.metrics import r2_score
from sklearn.model_selection import train_test_split


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('excel', help='Путь к Excel-файлу, например States.xlsx')
    parser.add_argument('--target', default='poverty')
    parser.add_argument('--output', default='results-regression')
    args = parser.parse_args()
    df = pd.read_excel(args.excel)
    df.info()
    numeric = df.drop(columns=['state'], errors='ignore').select_dtypes(include='number')
    if args.target not in numeric:
        parser.error('Целевой признак должен быть числовым')
    print(numeric.describe())
    # Для простого учебного примера используем только полные наблюдения.
    complete = numeric.dropna()
    X = complete.drop(columns=[args.target])
    y = complete[args.target]
    if X.shape[1] == 0 or len(y) < 10 or y.nunique() < 2:
        parser.error('Недостаточно данных или вариации для регрессии')
    X_train, X_test, y_train, y_test = train_test_split(
        X, y, train_size=0.8, random_state=4
    )
    model = LinearRegression()
    model.fit(X_train, y_train)
    y_pred = model.predict(X_test)
    print('Свободный член:', model.intercept_)
    print('Коэффициенты:\n', pd.Series(model.coef_, index=X.columns))
    print('R² на обучающей выборке:', model.score(X_train, y_train))
    print('R² на тестовой выборке:', r2_score(y_test, y_pred))
    out = Path(args.output)
    out.mkdir(parents=True, exist_ok=True)
    # Корреляции на обучающей выборке, чтобы не использовать тестовые данные при изучении признаков.
    corr = pd.concat([X_train, y_train], axis=1).corr()
    sns.heatmap(corr, annot=True, fmt='.2f', vmin=-1, vmax=1, cmap='coolwarm')
    plt.tight_layout()
    plt.savefig(out / 'correlation.png')
    plt.close()
    pd.DataFrame({'actual': y_test, 'predicted': y_pred}, index=y_test.index).to_csv(out / 'predictions.csv', index=False)


if __name__ == '__main__':
    main()
