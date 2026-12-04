import { describe, expect, it } from 'vitest';

describe('getComputedStyle test setup', () => {
  it('provides a default transform without breaking CSSStyleDeclaration methods', () => {
    const element = document.createElement('div');
    element.style.display = 'block';

    const styles = window.getComputedStyle(element);

    expect(styles.transform).toBe('none');
    expect(styles.getPropertyValue('display')).toBe('block');
  });

  it('preserves an existing transform', () => {
    const element = document.createElement('div');
    element.style.transform = 'translateX(10px)';

    expect(window.getComputedStyle(element).transform).toBe('translateX(10px)');
  });
});
